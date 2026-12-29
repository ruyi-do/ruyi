// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'ruyi';

  @override
  String get menuFile => 'File';

  @override
  String get menuSession => 'Session';

  @override
  String get newSession => 'New Session';

  @override
  String get newRealSession => 'New Real Session';

  @override
  String get newDryRunSession => 'New Dry-Run Session';

  @override
  String get openWorkspace => 'Open Workspace…';

  @override
  String get providerKeysMenu => 'Provider Keys…';

  @override
  String get preferencesMenu => 'Appearance & Language…';

  @override
  String get commandPaletteMenu => 'Command Palette…';

  @override
  String get compactContext => 'Compact Context';

  @override
  String get interruptTurn => 'Interrupt Turn';

  @override
  String get toggleSidebar => 'Toggle Sidebar';

  @override
  String get toggleInspector => 'Toggle Inspector';

  @override
  String get hideSidebar => 'Hide Sidebar';

  @override
  String get showSidebar => 'Show Sidebar';

  @override
  String get previousSession => 'Previous Session';

  @override
  String get nextSession => 'Next Session';

  @override
  String get sessionActions => 'Session actions';

  @override
  String get resume => 'Resume';

  @override
  String get fork => 'Fork';

  @override
  String get forkSession => 'Fork Session';

  @override
  String get archive => 'Archive';

  @override
  String get unarchive => 'Unarchive';

  @override
  String get exportJsonl => 'Export JSONL…';

  @override
  String get exportOtlp => 'Export OTLP Traces…';

  @override
  String get revealInFinder => 'Reveal in Finder';

  @override
  String get deleteAction => 'Delete';

  @override
  String get cancel => 'Cancel';

  @override
  String get saveAndReload => 'Save & Reload';

  @override
  String get saving => 'Saving…';

  @override
  String get startingHost => 'Starting…';

  @override
  String get disconnected => 'Disconnected';

  @override
  String get localLabel => 'Local';

  @override
  String get remoteLabel => 'Remote';

  @override
  String get offlineLabel => 'Offline';

  @override
  String get providerApiKeys => 'Provider API Keys';

  @override
  String get hostConnection => 'Host Connection';

  @override
  String missingAuthBanner(String providerName) {
    return 'No API key configured for $providerName. Configure or test it in Settings / Provider Keys (~/.ruyi/auth.json) to run real turns.';
  }

  @override
  String get configureKey => 'Configure Key';

  @override
  String get search => 'Search';

  @override
  String get hideSearch => 'Hide Search';

  @override
  String get filterSessionsHint => 'Filter sessions…';

  @override
  String get workspaces => 'Workspaces';

  @override
  String get archived => 'Archived';

  @override
  String get archivedOn => 'Archived';

  @override
  String get noSessionsYet => 'No sessions yet';

  @override
  String get deleteSessionTitle => 'Delete Session?';

  @override
  String deleteSessionBody(String sessionId) {
    return 'Delete $sessionId and its SQLite event log permanently?';
  }

  @override
  String get sessionsAndWorkspaces => 'Sessions & Workspaces';

  @override
  String get overviewAndEnv => 'Overview & Environment';

  @override
  String get diffAndSnapshots => 'Diff & Snapshots';

  @override
  String get backgroundJobs => 'Background Jobs';

  @override
  String get policyAndRules => 'Policy & Rules';

  @override
  String pendingInteractionsTooltip(int count) {
    return '$count pending approval/question';
  }

  @override
  String get selectOrCreateSession => 'Select or create a session to begin';

  @override
  String get createSession => 'Create Session';

  @override
  String filesChangedCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count files changed',
      one: '1 file changed',
    );
    return '$_temp0';
  }

  @override
  String get jumpToLatest => 'Jump to latest';

  @override
  String get copy => 'Copy';

  @override
  String get thinking => 'Thinking…';

  @override
  String approvalRequired(String toolName, String action) {
    return 'Approval required · $toolName ($action)';
  }

  @override
  String saveRuleLabel(String action, String resource) {
    return 'Save rule: $action $resource';
  }

  @override
  String get allowOnce => 'Allow Once';

  @override
  String get allowAlways => 'Allow Always';

  @override
  String get reject => 'Reject';

  @override
  String get customAnswerHint => 'Custom answer…';

  @override
  String get submit => 'Submit';

  @override
  String get composerHint => 'Ask ruyi… (⌘Enter to send)';

  @override
  String get quickActions => 'Quick actions';

  @override
  String get presetAndPolicy => 'Preset & Approval Policy';

  @override
  String get promptDelivery => 'Prompt delivery';

  @override
  String get selectModel => 'Select model';

  @override
  String get stopTurn => 'Stop turn';

  @override
  String get sendShortcut => 'Send (⌘Enter)';

  @override
  String turnsAndStepsTps(int turns, int steps, String tps) {
    String _temp0 = intl.Intl.pluralLogic(
      turns,
      locale: localeName,
      other: 'turns',
      one: 'turn',
    );
    String _temp1 = intl.Intl.pluralLogic(
      steps,
      locale: localeName,
      other: 'steps',
      one: 'step',
    );
    return '$turns $_temp0 $steps $_temp1 · $tps';
  }

  @override
  String tokensAndCache(String totalTokens, int cachePct) {
    return '$totalTokens · Cache $cachePct%';
  }

  @override
  String get overviewTab => 'Overview';

  @override
  String get diffTab => 'Diff';

  @override
  String get jobsTab => 'Jobs';

  @override
  String get policyTab => 'Policy';

  @override
  String get noActiveSession => 'No Active Session';

  @override
  String runningTurn(int turn) {
    return 'Running · Turn $turn';
  }

  @override
  String turnAndStep(int turn, int step) {
    return 'Turn $turn · Step $step';
  }

  @override
  String get createOrSelectHint =>
      'Create or select a session from the sidebar to start.';

  @override
  String get readyForInstruction => 'Ready for your next instruction.';

  @override
  String get metricTurns => 'Turns';

  @override
  String get metricTools => 'Tools';

  @override
  String get metricCache => 'Cache';

  @override
  String get metricCost => 'Cost';

  @override
  String get environmentSection => 'Environment';

  @override
  String snapshotsCount(int count) {
    return '$count snapshots';
  }

  @override
  String get viewAll => 'View all';

  @override
  String get noBackgroundJobs => 'No background jobs';

  @override
  String get artifactsAndChanges => 'Artifacts & Changes';

  @override
  String get openDiff => 'Open Diff';

  @override
  String get noFileDiffsYet => 'No file diffs loaded yet';

  @override
  String snapshotsRecordedHint(int count) {
    return '$count snapshot(s) recorded — open Diff tab to inspect';
  }

  @override
  String get hostLogs => 'Host Logs';

  @override
  String get stageUndo => 'Stage Undo';

  @override
  String get commitRevert => 'Commit Revert';

  @override
  String get redoCancel => 'Redo (Cancel)';

  @override
  String get snapshotsSection => 'Snapshots';

  @override
  String get noSnapshotsRecorded => 'No snapshots recorded';

  @override
  String get unifiedMode => 'Unified';

  @override
  String get splitMode => 'Split';

  @override
  String allFilesCount(int count) {
    return 'All ($count)';
  }

  @override
  String get noFileDifferences => '(no file differences)';

  @override
  String get outputAction => 'Output';

  @override
  String get killAction => 'Kill';

  @override
  String get emptyOutput => '(empty output)';

  @override
  String get refreshOutput => 'Refresh output';

  @override
  String get sendStdinHint => 'Send stdin to job…';

  @override
  String get sendAction => 'Send';

  @override
  String get approvalPolicySection => 'Approval Policy';

  @override
  String get savedRulesSection => 'Saved Rules';

  @override
  String get noSavedRules => 'No saved rules';

  @override
  String get removeRule => 'Remove rule';

  @override
  String get connectHostTitle => 'Connect Host';

  @override
  String get hostUrlLabel => 'Host URL';

  @override
  String get bearerTokenLabel => 'Bearer Token (optional)';

  @override
  String get useManagedHost => 'Use Managed Host';

  @override
  String get attachAction => 'Attach';

  @override
  String get providerKeysTitle => 'Provider Keys (auth.json)';

  @override
  String get hideKey => 'Hide key';

  @override
  String get showKey => 'Show key';

  @override
  String get keyConfiguredEnv =>
      'Configured via environment variable (optional override)';

  @override
  String get keyOptionalLocal => 'Optional for local provider';

  @override
  String get keyLeaveBlank => 'Leave blank to remove or use env var';

  @override
  String get commandPaletteHint => 'Type a command or session…';

  @override
  String get openOverviewCmd => 'Open Overview Inspector';

  @override
  String get openDiffCmd => 'Open Diff & Snapshots';

  @override
  String get openJobsCmd => 'Open Background Jobs';

  @override
  String get openPolicyCmd => 'Open Policy & Rules';

  @override
  String get settingsTitle => 'Appearance & Language';

  @override
  String get themeSection => 'Theme';

  @override
  String get themeSystem => 'System';

  @override
  String get themeLight => 'Light';

  @override
  String get themeDark => 'Dark';

  @override
  String get languageSection => 'Language';

  @override
  String get languageSystem => 'System Default';

  @override
  String get languageEnglish => 'English';

  @override
  String get languageChinese => '简体中文';

  @override
  String get done => 'Done';

  @override
  String get updatesSection => 'Updates';

  @override
  String currentVersionLabel(String version) {
    return 'Current version: $version';
  }

  @override
  String get checkForUpdates => 'Check for Updates';

  @override
  String get checkForUpdatesCmd => 'Check for Updates…';

  @override
  String get checkingForUpdates => 'Checking for updates…';

  @override
  String get upToDate => 'You are up to date';

  @override
  String updateAvailable(String version) {
    return 'Version $version is available';
  }

  @override
  String get downloadAndUpdate => 'Download Update';

  @override
  String downloadingUpdate(int percent) {
    return 'Downloading update… $percent%';
  }

  @override
  String get verifyingUpdate => 'Verifying checksum…';

  @override
  String get restartAndInstall => 'Restart & Install';

  @override
  String get installingUpdate => 'Starting updater…';

  @override
  String get openReleasePage => 'Open Release Page';

  @override
  String get retryCheck => 'Retry';

  @override
  String updateFailed(String error) {
    return 'Update check failed: $error';
  }

  @override
  String get clearAction => 'Clear';

  @override
  String get hostOfflineKeysNotice =>
      'Host is currently offline. Keys will be saved locally to ~/.ruyi/auth.json and take effect when the host connects.';

  @override
  String get reasoningLabel => 'Reasoning';

  @override
  String get toolResultLabel => 'Result';

  @override
  String get toolErrorLabel => 'Error';

  @override
  String get requestFailed => 'Request failed';

  @override
  String get approvalRequested => 'Approval requested';

  @override
  String get presetBuild => 'Preset: build';

  @override
  String get presetPlan => 'Preset: plan';

  @override
  String get approvalAsk => 'Approval: ask';

  @override
  String get approvalNever => 'Approval: never';

  @override
  String get policyAsk => 'Ask';

  @override
  String get policyNever => 'Never';

  @override
  String policyDigestLabel(String digest) {
    return 'Digest: $digest';
  }

  @override
  String get copySessionId => 'Copy Session ID';

  @override
  String get sessionIdCopied => 'Session ID copied';

  @override
  String get noMatchingSessions => 'No matching sessions';

  @override
  String get justNow => 'now';

  @override
  String minutesAgo(int count) {
    return '${count}m';
  }

  @override
  String hoursAgo(int count) {
    return '${count}h';
  }

  @override
  String daysAgo(int count) {
    return '${count}d';
  }

  @override
  String get pluginsTitle => 'Plugins';

  @override
  String get skillsTab => 'Skills';

  @override
  String get mcpTab => 'MCP';

  @override
  String get newSkill => 'New Skill';

  @override
  String get addMcpServer => 'Add Server';

  @override
  String get searchPluginsHint => 'Search skills or MCP servers…';

  @override
  String get noSkillsFound => 'No local skills found';

  @override
  String get noMcpServersConfigured => 'No MCP servers configured';

  @override
  String get skillNameLabel => 'Skill Name';

  @override
  String get skillDescLabel => 'Description';

  @override
  String get skillScopeWorkspace => 'Workspace';

  @override
  String get skillScopeGlobal => 'Global';

  @override
  String get mcpNameLabel => 'Server Name';

  @override
  String get mcpCommandLabel => 'Command';

  @override
  String get mcpArgsLabel => 'Arguments (space-separated)';

  @override
  String get mcpUrlLabel => 'Endpoint URL';

  @override
  String get mcpTransportStdio => 'stdio';

  @override
  String get mcpTransportHttp => 'http';

  @override
  String get createAction => 'Create';

  @override
  String get saveAction => 'Save';

  @override
  String get editAction => 'Edit';

  @override
  String get refreshAction => 'Refresh';

  @override
  String get mcpConfigHint => 'Saved to ~/.ruyi/mcp.json';

  @override
  String get providersSection => 'Model Providers';

  @override
  String get providersDialogSubtitle =>
      'Supports DeepSeek Official, Magpie local gateway, and OpenAI-compatible custom gateways. Keys are stored in ~/.ruyi/auth.json.';

  @override
  String get providerDeepSeekTitle => 'DeepSeek Official';

  @override
  String get providerDeepSeekDesc =>
      'Direct API with built-in deepseek-flash, deepseek-chat, and deepseek-v4-pro';

  @override
  String get providerMagpieTitle => 'Magpie Local Gateway';

  @override
  String get providerMagpieDesc =>
      'OpenAI-compatible local gateway with auto-discovery via /v1/models';

  @override
  String get apiKeyLabel => 'API Key';

  @override
  String get magpieKeyOptionalLabel => 'Gateway Key (optional)';

  @override
  String get magpieKeyOptionalHint =>
      'Not required locally unless gateway authentication is enabled';

  @override
  String get providerStatusConfigured => 'Configured';

  @override
  String get providerStatusUnconfigured => 'Not configured';

  @override
  String get providerStatusLocalOptional => 'Local (optional key)';

  @override
  String get providerStatusEnv => 'Env var';

  @override
  String get providerStatusAuthFile => 'Saved key';

  @override
  String providerModelsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count models',
      one: '1 model',
    );
    return '$_temp0';
  }

  @override
  String get syncModels => 'Sync Models';

  @override
  String get syncingModels => 'Syncing…';

  @override
  String syncModelsDone(int count) {
    return 'Synced $count models';
  }

  @override
  String get syncModelsEmpty => 'No models found — make sure Magpie is running';

  @override
  String get retry => 'Retry';

  @override
  String get rename => 'Rename';

  @override
  String get copied => 'Copied to clipboard';

  @override
  String get openInEditor => 'Open in editor';

  @override
  String get close => 'Close';

  @override
  String get save => 'Save';

  @override
  String get delete => 'Delete';

  @override
  String get testConnection => 'Test connection';

  @override
  String get modeReal => 'Real';

  @override
  String get modeDryRun => 'Dry-run';

  @override
  String get modeReplay => 'Replay';

  @override
  String get forkAtMessage => 'Fork from here';

  @override
  String get rollbackToHere => 'Rollback to here';

  @override
  String get kernelMissingTitle => 'Kernel not connected';

  @override
  String get kernelMissingBody =>
      'Kernel binary is unavailable. Prompts cannot run until the host and kernel are ready.';

  @override
  String get dataManagement => 'Data management';

  @override
  String get clearUnusedBlobs => 'Clean unused blobs';

  @override
  String get updateChannel => 'Update channel';

  @override
  String get confirmDeleteTitle => 'Confirm delete';
}
