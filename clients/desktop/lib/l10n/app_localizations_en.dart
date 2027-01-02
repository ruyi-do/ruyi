// ignore: unused_import
import 'package:intl/intl.dart' as intl;

import 'app_localizations.dart';

// ignore_for_file: type=lint

/// The translations for English (`en`).
class AppLocalizationsEn extends AppLocalizations {
  AppLocalizationsEn([String locale = 'en']) : super(locale);

  @override
  String get appTitle => 'Ruyi';

  @override
  String get menuFile => 'File';

  @override
  String get menuSession => 'Session';

  @override
  String get newSession => 'New Session';

  @override
  String get newRealSession => 'New session';

  @override
  String get newDryRunSession => 'New dry-run session';

  @override
  String get openWorkspace => 'Open Workspace…';

  @override
  String get providerKeysMenu => 'Provider Keys…';

  @override
  String get preferencesMenu => 'Settings…';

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
  String get search => 'Filter sessions';

  @override
  String get hideSearch => 'Hide filter';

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
  String get composerHint => 'Ask Ruyi… (⌘Enter to send)';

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
    return 'Total $totalTokens · Cache $cachePct%';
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
  String get redoCancel => 'Cancel Revert';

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
  String get settingsTitle => 'Settings';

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
  String get clearUnusedBlobs => 'Clean unused cache';

  @override
  String get updateChannel => 'Update channel';

  @override
  String get confirmDeleteTitle => 'Confirm delete';

  @override
  String get uiFeedbackConfirm => 'Confirm';

  @override
  String get providerAuthDlgHostClientIsNotConfigured =>
      'Host client is not configured';

  @override
  String get providerAuthDlgOfficialAnthropicMessagesApiClaud =>
      'Official Anthropic Messages API (Claude models).';

  @override
  String get connectHostDlgEnterAValidHttpOr =>
      'Enter a valid http:// or https:// URL';

  @override
  String get connectHostDlgAttachToAnAlreadyRunning =>
      'Attach to an already running remote or local ruyi-host daemon.';

  @override
  String get connectHostDlgShowToken => 'Show token';

  @override
  String get connectHostDlgHideToken => 'Hide token';

  @override
  String get connectHostDlgCopyLogs => 'Copy logs';

  @override
  String get pluginsViewMcpRuntimeReloaded => 'MCP runtime reloaded';

  @override
  String get pluginsViewReloadFailed => 'Reload failed';

  @override
  String get pluginsViewMcpReloadFailed => 'MCP reload failed';

  @override
  String get pluginsViewConnectionFailed => 'Connection failed';

  @override
  String get pluginsViewHostApiIsNotConnected => 'Host API is not connected';

  @override
  String get pluginsViewDeleteSkill => 'Delete skill?';

  @override
  String pluginsViewThisRemovesRuyiSkillsOnly(String sName) {
    return 'This removes ~/.ruyi/skills/$sName. Only user skills under ~/.ruyi can be deleted here.';
  }

  @override
  String get pluginsViewDeleteMcpServer => 'Delete MCP server?';

  @override
  String pluginsViewRemoveFromRuyiMcpJson(String entryName) {
    return 'Remove \"$entryName\" from ~/.ruyi/mcp.json? Running sessions will lose its tools after reload.';
  }

  @override
  String get pluginsViewFilterSkills => 'Filter skills…';

  @override
  String get pluginsViewFilterMcpServers => 'Filter MCP servers…';

  @override
  String get pluginsViewBackToWorkbench => 'Back to workbench';

  @override
  String get pluginsViewClearSearch => 'Clear search';

  @override
  String get pluginsViewReloadMcpRuntime => 'Reload MCP runtime';

  @override
  String get pluginsViewExtensionsHookSkillRuntimeEnabled =>
      'Extensions: hook / skill runtime enabled; tool / agent are validation previews only. Subagents: agent manifests run through subagent.parallel; the built-in kernel subagent tool still uses its fixed template.';

  @override
  String get pluginsViewAll => 'All';

  @override
  String get pluginsViewSelectASkillToInspect =>
      'Select a skill to inspect its instructions';

  @override
  String get pluginsViewEditSkill => 'Edit skill';

  @override
  String get pluginsViewPathCopied => 'Path copied';

  @override
  String get pluginsViewPreview => 'Preview';

  @override
  String get pluginsViewSource => 'Source';

  @override
  String get pluginsViewMcpRuntimeIsNotAttached =>
      'MCP runtime is not attached. Changes are saved to ~/.ruyi/mcp.json and take effect after the host starts its MCP runtime.';

  @override
  String pluginsViewConnectedTools(String count) {
    return 'Connected · $count tools';
  }

  @override
  String get pluginsViewConnecting => 'connecting';

  @override
  String get pluginsViewError => 'error';

  @override
  String get pluginsViewDisabled => 'disabled';

  @override
  String get pluginsViewNotAttached => 'not attached';

  @override
  String get pluginsViewInstructionsMarkdown => 'Instructions (Markdown)';

  @override
  String get customProviderDlgProviderIdMustStartWith =>
      'Provider ID must start with a lowercase letter/digit (a-z, 0-9, -, _).';

  @override
  String get customProviderDlgBaseUrlMustBeA =>
      'Base URL must be a valid http:// or https:// URL.';

  @override
  String get customProviderDlgHostDaemonIsNotConnected =>
      'Host daemon is not connected.';

  @override
  String get customProviderDlgEditProvider => 'Edit Provider';

  @override
  String get customProviderDlgAddCustomProvider => 'Add Custom Provider';

  @override
  String get customProviderDlgProviderId => 'Provider ID';

  @override
  String get customProviderDlgDisplayName => 'Display Name';

  @override
  String get customProviderDlgBaseUrl => 'Base URL';

  @override
  String get customProviderDlgProtocol => 'Protocol';

  @override
  String get customProviderDlgThinkingFormat => 'Thinking Format';

  @override
  String get customProviderDlgNone => 'None';

  @override
  String get customProviderDlgDeepseekObject => 'DeepSeek object';

  @override
  String get customProviderDlgApiKey => 'API Key';

  @override
  String get customProviderDlgLeaveBlankToKeepExisting =>
      'Leave blank to keep existing key';

  @override
  String get customProviderDlgAuthOptionalLocalEndpoint =>
      'Auth optional (local endpoint)';

  @override
  String get customProviderDlgModelsIdOrIdName =>
      'Models (id or id:name, comma or newline separated)';

  @override
  String get customProviderDlgTesting => 'Testing...';

  @override
  String get customProviderDlgTest => 'Test';

  @override
  String get customProviderDlgSaving => 'Saving...';

  @override
  String get extExtensionSaved => 'Extension saved';

  @override
  String get extDeleteExtension => 'Delete extension?';

  @override
  String extThisRemovesRuyiExtensionsJson(String entryId) {
    return 'This removes ~/.ruyi/extensions/$entryId.json immediately.';
  }

  @override
  String get extConnectToTheHostTo =>
      'Connect to the host to manage user extension manifests in ~/.ruyi/extensions.';

  @override
  String get extCouldNotLoadExtensions => 'Could not load extensions';

  @override
  String get extManageUserManifestsForHooks =>
      'Manage user manifests for hooks, skills, tools and agents. Workspace .ruyi/extensions entries remain read-only here.';

  @override
  String get extReload => 'Reload';

  @override
  String get extAddExtension => 'Add extension';

  @override
  String get extEnableAll => 'Enable all';

  @override
  String get extDisableAll => 'Disable all';

  @override
  String get extNoExtensionManifests => 'No extension manifests';

  @override
  String get extHookAndSkillManifestsTake =>
      'Hook and skill manifests take effect immediately after saving; tool and agent manifests are validated previews.';

  @override
  String extNoExtensions(String kindFilter) {
    return 'No $kindFilter extensions';
  }

  @override
  String get extSubagentManifests => 'Subagent manifests';

  @override
  String get extReadOnlyListOfRuyi =>
      'Read-only list of ~/.ruyi/subagents and workspace .ruyi/subagents manifests resolved by subagent.parallel. The built-in kernel subagent tool uses a fixed template.';

  @override
  String get extCouldNotLoadSubagentManifests =>
      'Could not load subagent manifests';

  @override
  String get extNoSubagentManifestsAddJson =>
      'No subagent manifests. Add JSON files under ~/.ruyi/subagents or <workspace>/.ruyi/subagents.';

  @override
  String get extEditExtension => 'Edit extension';

  @override
  String get extDeleteExtension2 => 'Delete extension';

  @override
  String get extModeDefaultTools => 'Mode-default tools';

  @override
  String get extDefaultModel => 'default model';

  @override
  String extSteps(String maxSteps) {
    return '≤ $maxSteps steps';
  }

  @override
  String get extDefaultStepLimit => 'default step limit';

  @override
  String get extReadOnly => 'read-only';

  @override
  String get extReadWrite => 'read/write';

  @override
  String get extIdMustMatchAZa =>
      'ID must match ^[a-zA-Z0-9][a-zA-Z0-9._-]{0,63}\$';

  @override
  String get extNameMustNotBeEmpty => 'Name must not be empty';

  @override
  String get extHookCommandMustNotBe => 'Hook command must not be empty';

  @override
  String get extSkillPathMustNotBe => 'Skill path must not be empty';

  @override
  String get extId => 'ID';

  @override
  String get extVersion => 'Version';

  @override
  String get extName => 'Name';

  @override
  String get extKind => 'Kind';

  @override
  String get extEnabled => 'Enabled';

  @override
  String get extSkillDirectoryRelativeToManifest =>
      'Skill directory (relative to manifest)';

  @override
  String get extTheDirectoryMustStayInside =>
      'The directory must stay inside ~/.ruyi/extensions and contain SKILL.md.';

  @override
  String get extEvent => 'Event';

  @override
  String get extPretoolBeforeTool => 'preTool · before tool';

  @override
  String get extPosttoolAfterTool => 'postTool · after tool';

  @override
  String get extUserpromptsubmitBeforePrompt =>
      'userPromptSubmit · before prompt';

  @override
  String get extStopAfterTurn => 'stop · after turn';

  @override
  String get extPrellmBeforeModelCall => 'preLLM · before model call';

  @override
  String get extPostllmAfterModelCall => 'postLLM · after model call';

  @override
  String get extToolsAllSupportedToolsNone =>
      'Tools · all supported tools (none selected)';

  @override
  String get extCommand => 'Command';

  @override
  String get extCapabilities => 'Capabilities';

  @override
  String get extLimitsOptional => 'Limits (optional)';

  @override
  String get hooksHookSaved => 'Hook saved';

  @override
  String get hooksExtensionHookUpdated => 'Extension Hook updated';

  @override
  String get hooksDeleteHook => 'Delete Hook?';

  @override
  String get hooksThisRemovesTheHookFrom =>
      'This removes the Hook from ~/.ruyi/hooks.json immediately.';

  @override
  String get hooksRuntimeStatisticsWillAppearHere =>
      'Runtime statistics will appear here after the first Hook run (current host process only).';

  @override
  String get hooksConnectToTheHostTo =>
      'Connect to the host to manage lifecycle hooks stored in ~/.ruyi/hooks.json.';

  @override
  String get hooksCouldNotLoadHooksJson => 'Could not load hooks.json';

  @override
  String get hooksNoHooksConfigured => 'No hooks configured';

  @override
  String get hooksCreateAHookToIntercept =>
      'Create a Hook to intercept prompts, enrich tool results, or stop a turn early.';

  @override
  String get hooksNewHook => 'New Hook';

  @override
  String get hooksBrowseExtensions => 'Browse extensions';

  @override
  String get hooksShellCommandsRunBeforeOr =>
      'Shell commands run before or after tool calls. Higher priority runs first; empty tool selection applies to all tools.';

  @override
  String get hooksExtensionHooks => 'Extension Hooks';

  @override
  String get hooksHookKindManifestsFromRuyi =>
      'Hook-kind manifests from ~/.ruyi/extensions (toggle here) and workspace .ruyi/extensions (read-only). Edit manifest contents in Extensions.';

  @override
  String hooksRunsOkNonZeroErrors(
    String total,
    String ok,
    String nonZero,
    String errors,
  ) {
    return '$total runs · $ok ok · $nonZero non-zero · $errors errors';
  }

  @override
  String get hooksRuntimeStatistics => 'Runtime statistics';

  @override
  String get hooksInMemoryCountersSinceHost =>
      'In-memory counters since host start; reset on restart.';

  @override
  String hooksIssues(String event, String total, String issues) {
    return '$event ×$total · $issues issues';
  }

  @override
  String get hooksAllTools => 'All tools';

  @override
  String get hooksEditHook => 'Edit Hook';

  @override
  String get hooksDeleteHook2 => 'Delete Hook';

  @override
  String get hooksReadOnly => 'Read-only';

  @override
  String get hooksEnabled => 'Enabled';

  @override
  String get hooksDisabled => 'Disabled';

  @override
  String get hooksPriority => 'Priority';

  @override
  String get hooksToolsAllToolsNoneSelected =>
      'Tools · all tools (none selected)';

  @override
  String get hooksCommandMustNotBeEmpty => 'Command must not be empty';

  @override
  String get schedulesScheduleSaved => 'Schedule saved';

  @override
  String get schedulesScheduleStarted => 'Schedule started';

  @override
  String schedulesStartedSession(String sessionId) {
    return 'Started session $sessionId';
  }

  @override
  String get schedulesDeleteSchedule => 'Delete schedule?';

  @override
  String get schedulesThisRemovesTheScheduleImmediately =>
      'This removes the schedule immediately. Sessions it created are kept.';

  @override
  String get schedulesConnectToTheHostTo =>
      'Connect to the host to manage scheduled tasks stored in ~/.ruyi/schedules.json.';

  @override
  String get schedulesCouldNotLoadSchedules => 'Could not load schedules';

  @override
  String get schedulesCronSchedulesCreateANew =>
      'Cron schedules create a new session and enqueue the prompt while ruyi-host is running.';

  @override
  String get schedulesAddSchedule => 'Add schedule';

  @override
  String get schedulesNoScheduledTasks => 'No scheduled tasks';

  @override
  String get schedulesAddACronScheduleTo =>
      'Add a cron schedule to start recurring work automatically.';

  @override
  String get schedulesUntitledSchedule => 'Untitled schedule';

  @override
  String get schedulesDefaultWorkspace => 'Default workspace';

  @override
  String schedulesNext(String next) {
    return 'Next $next';
  }

  @override
  String get schedulesPaused => 'Paused';

  @override
  String schedulesLast(String last) {
    return 'Last $last';
  }

  @override
  String schedulesZone(String trim) {
    return 'Zone $trim';
  }

  @override
  String get schedulesRunNow => 'Run now';

  @override
  String get schedulesEditSchedule => 'Edit schedule';

  @override
  String get schedulesDeleteSchedule2 => 'Delete schedule';

  @override
  String get schedulesCronMustNotBeEmpty => 'Cron must not be empty';

  @override
  String get schedulesPromptMustNotBeEmpty => 'Prompt must not be empty';

  @override
  String get schedulesWorkspaceRootMustBeAn =>
      'Workspace root must be an absolute path';

  @override
  String get schedulesNameOptional => 'Name (optional)';

  @override
  String get schedulesWeekdayStandupSummary => 'Weekday standup summary';

  @override
  String get schedulesCronMinuteHourDayMonth =>
      'Cron (minute hour day month weekday)';

  @override
  String get schedulesTimezoneOptionalIanaName =>
      'Timezone (optional IANA name)';

  @override
  String get schedulesCronIsEvaluatedInThis =>
      'Cron is evaluated in this timezone. Leave empty to use the host local timezone.';

  @override
  String get schedulesWorkspaceRootOptionalAbsolutePath =>
      'Workspace root (optional absolute path)';

  @override
  String get schedulesLeaveEmptyToUseThe =>
      'Leave empty to use the host default workspace.';

  @override
  String get schedulesPrompt => 'Prompt';

  @override
  String get settingsdlgGeneral => 'General';

  @override
  String get settingsdlgAppearance => 'Appearance';

  @override
  String get settingsdlgExtensions => 'Extensions';

  @override
  String get settingsdlgHook => 'Hook';

  @override
  String get settingsdlgSchedules => 'Schedules';

  @override
  String get settingsdlgChangesAreSavedAutomatically =>
      'Changes are saved automatically';

  @override
  String get settingsdlgStable => 'Stable';

  @override
  String get settingsdlgPreview => 'Preview';

  @override
  String get settingsdlgHostIsNotConfigured => 'Host is not configured';

  @override
  String get settingsdlgUnusedCacheFilesUnderRuyi =>
      'Unused cache files under ~/.ruyi/blobs will be deleted. Session events are not modified.';

  @override
  String settingsdlgDeletedUnusedCacheFiles(String count) {
    return 'Deleted $count unused cache files';
  }

  @override
  String get settingsdlgDiagnosticsCopiedNoSecretsIncluded =>
      'Diagnostics copied (no secrets included)';

  @override
  String get settingsdlgRunHealthCheck => 'Run health check';

  @override
  String get settingsdlgCopyDiagnostics => 'Copy diagnostics';

  @override
  String get settingsdlgNoFailuresRecorded => 'no failures recorded';

  @override
  String settingsdlgAllTrackedHealthy(String entriesLength) {
    return 'all $entriesLength tracked healthy';
  }

  @override
  String settingsdlgDegraded(String degradedLength, String entriesLength) {
    return '$degradedLength/$entriesLength degraded';
  }

  @override
  String get settingsdlgProviders => 'providers';

  @override
  String get settingsdlgAddProvider => 'Add provider';

  @override
  String get settingsdlgEditProvider => 'Edit provider';

  @override
  String get settingsdlgUseRrggbbFormat => 'Use #RRGGBB format';

  @override
  String get settingsdlgThemeJsonCopiedToClipboard =>
      'Theme JSON copied to clipboard';

  @override
  String get settingsdlgThemeImported => 'Theme imported';

  @override
  String settingsdlgInvalidJson(String eMessage) {
    return 'Invalid JSON: $eMessage';
  }

  @override
  String get settingsdlgContrast => 'Contrast';

  @override
  String get settingsdlgStrongerBordersAndHigherText =>
      'Stronger borders and higher text contrast';

  @override
  String get settingsdlgStandard => 'Standard';

  @override
  String get settingsdlgHigh => 'High';

  @override
  String get settingsdlgReduceMotion => 'Reduce motion';

  @override
  String get settingsdlgDisableNonEssentialAnimationsAnd =>
      'Disable non-essential animations and page transitions';

  @override
  String get settingsdlgAccentColor => 'Accent color';

  @override
  String get settingsdlgCustomHex => 'Custom hex';

  @override
  String get settingsdlgApply => 'Apply';

  @override
  String get settingsdlgUiFont => 'UI font';

  @override
  String get settingsdlgSystemDefault => 'System default';

  @override
  String get settingsdlgCodeFont => 'Code font';

  @override
  String get settingsdlgCodeFontSize => 'Code font size';

  @override
  String get settingsdlgDecrease => 'Decrease';

  @override
  String get settingsdlgIncrease => 'Increase';

  @override
  String get settingsdlgImportJson => 'Import JSON';

  @override
  String get settingsdlgExportJson => 'Export JSON';

  @override
  String get settingsdlgResetDefaults => 'Reset defaults';

  @override
  String get settingsdlgPrimary => 'Primary';

  @override
  String get settingsdlgShapeTheNextStep => 'Shape the next step';

  @override
  String get settingsdlgReadyWhenYouAreHere =>
      'Ready when you are — here is the plan.';

  @override
  String get settingsdlgImportThemeJson => 'Import theme JSON';

  @override
  String get settingsdlgImport => 'Import';

  @override
  String get wbPageWindowIsTooNarrowTo =>
      'Window is too narrow to show the sidebar';

  @override
  String get wbPageHostIsNotConnected => 'Host is not connected';

  @override
  String get wbPageWindow => 'Window';

  @override
  String get wbPageResizeSidebar => 'Resize sidebar';

  @override
  String get wbPageResizeInspector => 'Resize inspector';

  @override
  String get cmddlgActions => 'Actions';

  @override
  String get cmddlgNewReplaySession => 'New replay session';

  @override
  String get cmddlgOpenFiles => 'Open Files';

  @override
  String get cmddlgOpenBrowser => 'Open Browser';

  @override
  String get cmddlgExportSessionAsMarkdownReport =>
      'Export session as Markdown report';

  @override
  String get cmddlgSessions => 'Sessions';

  @override
  String get cmddlgUntitledSession => 'Untitled session';

  @override
  String get cmddlgSkills => 'Skills';

  @override
  String get cmddlgFiles => 'Files';

  @override
  String get cmddlgMessages => 'Messages';

  @override
  String get cmddlgMessageResult => 'Message result';

  @override
  String get cmddlgUser => 'User';

  @override
  String get cmddlgAssistant => 'Assistant';

  @override
  String get cmddlgTitles => 'Titles';

  @override
  String get cmddlgNoMatchingCommands => 'No matching commands';

  @override
  String get cmddlgLoadingMessages => 'Loading messages…';

  @override
  String get cmddlgLoadMoreMessages => 'Load more messages';

  @override
  String get cmddlgSelectOpenEscClose => '↑↓ Select · ⏎ Open · esc Close';

  @override
  String cmddlgResults(String entriesLength) {
    return '$entriesLength results';
  }

  @override
  String get cmpSwitchPresetToPlanMode => 'Switch preset to plan mode';

  @override
  String get cmpSwitchPresetToBuildMode => 'Switch preset to build mode';

  @override
  String get cmpCompactConversationContext => 'Compact conversation context';

  @override
  String get cmpCreateADryRunSession => 'Create a dry-run session';

  @override
  String get cmpCreateAReplaySession => 'Create a replay session';

  @override
  String get cmpCreateANewSession => 'Create a new session';

  @override
  String get cmpSkill => 'Skill';

  @override
  String cmpAttachmentSkipped(String name, String reason) {
    return 'Attachment \"$name\" skipped: $reason';
  }

  @override
  String cmpUnsupportedType(String mime) {
    return 'unsupported type $mime';
  }

  @override
  String get cmpExceeds10MbLimit => 'exceeds 10 MB limit';

  @override
  String get cmpUnableToOpenFilePicker => 'Unable to open file picker';

  @override
  String get cmpSendFailedDraftRestored => 'Send failed — draft restored';

  @override
  String get cmpNoMatchingWorkspaceFiles => 'No matching workspace files';

  @override
  String get cmpNewReplaySession => 'New Replay Session';

  @override
  String get cmpAttachFiles => 'Attach files…';

  @override
  String get cmpMode => 'Mode';

  @override
  String get cmpBuild => 'Build';

  @override
  String get cmpEditFilesAndRunTools => 'Edit files and run tools';

  @override
  String get cmpPlan => 'Plan';

  @override
  String get cmpReadOnlyPlanningMode => 'Read-only planning mode';

  @override
  String get cmpApproval => 'Approval';

  @override
  String get cmpAsk => 'Ask';

  @override
  String get cmpConfirmBeforeSensitiveOps => 'Confirm before sensitive ops';

  @override
  String get cmpNeverAskDeny => 'Never ask (deny)';

  @override
  String get cmpApprovalRequiredActionsAreRejected =>
      'Approval-required actions are rejected without prompting';

  @override
  String get cmpDeny => 'Deny';

  @override
  String get cmpDelivery => 'Delivery';

  @override
  String get cmpSteer => 'Steer';

  @override
  String get cmpInterruptAndGuideNow => 'Interrupt and guide now';

  @override
  String get cmpQueue => 'Queue';

  @override
  String get cmpWaitForCurrentTurnTo => 'Wait for current turn to finish';

  @override
  String get cmpReasoningEffortHigherIsSlower =>
      'Reasoning effort: higher is slower, usually more stable';

  @override
  String get cmpReasoningEffort => 'Reasoning effort';

  @override
  String get cmpAuto => 'Auto';

  @override
  String get cmpModelDefault => 'Model default';

  @override
  String get cmpOff => 'Off';

  @override
  String get cmpFastestReply => 'Fastest reply';

  @override
  String get cmpLow => 'Low';

  @override
  String get cmpLightThinking => 'Light thinking';

  @override
  String get cmpMedium => 'Medium';

  @override
  String get cmpBalancedDepth => 'Balanced depth';

  @override
  String get cmpHigh => 'High';

  @override
  String get cmpDeepReasoning => 'Deep reasoning';

  @override
  String get cmpMax => 'Max';

  @override
  String get cmpMaximumBudget => 'Maximum budget';

  @override
  String cmpReasoning(String valueLabel) {
    return 'Reasoning: $valueLabel';
  }

  @override
  String get cmpSwitchWorkspace => 'Switch workspace';

  @override
  String cmpContextWindowLimitTok(String contextLimit) {
    return 'Context window limit: $contextLimit tok';
  }

  @override
  String cmpTotalCacheNA(String totalTokensText) {
    return 'Total $totalTokensText · Cache n/a';
  }

  @override
  String get cmpctrlStartingHost => 'Starting host…';

  @override
  String get cmpctrlStartingLocalHost => 'Starting local host';

  @override
  String cmpctrlResponseTimeout(String endpointLabel) {
    return '$endpointLabel · Response timeout';
  }

  @override
  String cmpctrlConnectionIssue(String endpointLabel) {
    return '$endpointLabel · Connection issue';
  }

  @override
  String get cmpctrlLocalConnected => 'Local · Connected';

  @override
  String get cmpctrlHostConnection => 'Host connection';

  @override
  String get cmpctrlHostOffline => 'Host offline';

  @override
  String get cmpPickersNoConfiguredModelsAddA =>
      'No configured models. Add a provider key in Settings.';

  @override
  String get cmpPickersContextDetails => 'Context details';

  @override
  String cmpPickersContext(String usagePct) {
    return 'Context $usagePct%';
  }

  @override
  String get contextBreakdownDlgContextBreakdown => 'Context Breakdown';

  @override
  String get contextBreakdownDlgCurrentWindow => 'Current window';

  @override
  String get contextBreakdownDlgUsedInWindow => 'Used in window';

  @override
  String get contextBreakdownDlgRemainingWindow => 'Remaining window';

  @override
  String get contextBreakdownDlgSessionCumulative => 'Session cumulative';

  @override
  String get contextBreakdownDlgCacheRead => 'Cache read';

  @override
  String get contextBreakdownDlgCacheWrite => 'Cache write';

  @override
  String get contextBreakdownDlgFreshInput => 'Fresh input';

  @override
  String get contextBreakdownDlgModelOutput => 'Model output';

  @override
  String get contextBreakdownDlgCost => 'cost';

  @override
  String get contextBreakdownDlgCacheHit => 'cache hit';

  @override
  String get contextBreakdownDlgCompactions => 'compactions';

  @override
  String get contextBreakdownDlgSeriesStarts => 'series starts';

  @override
  String get contextBreakdownDlgToolCalls => 'tool calls';

  @override
  String get contextBreakdownDlgEnabledSkills => 'enabled skills';

  @override
  String get filePreviewDlgNoFilePathAvailable => 'No file path available';

  @override
  String get filePreviewDlgFileNotFoundOnDisk => 'File not found on disk';

  @override
  String get filePreviewDlgTruncatedForPreview => 'truncated for preview';

  @override
  String get filePreviewDlgReferenceAddedToComposer =>
      'Reference added to composer';

  @override
  String get filePreviewDlgAddToChat => 'Add to chat';

  @override
  String get filePreviewDlgUnableToDecodeImage => 'Unable to decode image';

  @override
  String get filePreviewDlgPdfHtmlPreviewsOpenIn =>
      'PDF/HTML previews open in your default app.';

  @override
  String get filePreviewDlgEmptyTable => 'Empty table';

  @override
  String get filesTabNewFolder => 'New folder';

  @override
  String get filesTabNewFile => 'New file';

  @override
  String get filesTabRenameMove => 'Rename / move';

  @override
  String filesTabDelete(String relPath) {
    return 'Delete \"$relPath\"?';
  }

  @override
  String get filesTabThisPermanentlyRemovesTheFile =>
      'This permanently removes the file or directory from the workspace.';

  @override
  String get filesTabFilterFiles => 'Filter files…';

  @override
  String get filesTabOpenAWorkspaceFirst => 'Open a workspace first';

  @override
  String get filesTabNoMatchingFiles => 'No matching files';

  @override
  String get filesTabChooseAProjectFolderTo =>
      'Choose a project folder to browse and edit files.';

  @override
  String get filesTabTryADifferentFilterKeyword =>
      'Try a different filter keyword or refresh.';

  @override
  String get filesTabAddReference => 'Add @ reference';

  @override
  String get filesTabCommitWorkspaceChanges => 'Commit workspace changes';

  @override
  String get filesTabStagesAndCommitsAllUncommitted =>
      'Stages and commits all uncommitted changes in this session workspace. Review the Uncommitted diff first.';

  @override
  String get filesTabCommitMessage => 'Commit message';

  @override
  String get filesTabCommit => 'Commit';

  @override
  String get jobsTabBackgroundJobsAndTheirOutput =>
      'Background jobs and their output appear here.';

  @override
  String get jobsTabRunning => 'running';

  @override
  String get jobsTabExited => 'exited';

  @override
  String get jobsTabKilled => 'killed';

  @override
  String get jobsTabNewline => '↵ newline';

  @override
  String get reviewTabReviewComment => 'Review comment';

  @override
  String get reviewTabDescribeTheIssueOrFollow =>
      'Describe the issue or follow-up…';

  @override
  String get reviewTabReviewCommentSaved => 'Review comment saved';

  @override
  String get reviewTabCommentAddedToComposer => 'Comment added to composer';

  @override
  String get reviewTabReviewComments => 'Review comments:\n';

  @override
  String reviewTabReviewCommentsAddedToComposer(String commentsLength) {
    return '$commentsLength review comments added to composer';
  }

  @override
  String get reviewTabRevertThisFile => 'Revert this file?';

  @override
  String reviewTabStagesARevertOfTo(String path, String arg2) {
    return 'Stages a revert of \"$path\" to snapshot $arg2. Other files stay unchanged; you can cancel before committing.';
  }

  @override
  String get reviewTabStageFileRevert => 'Stage file revert';

  @override
  String get reviewTabMergeWorktreeBack => 'Merge worktree back?';

  @override
  String reviewTabMergeIntoInTheMain(
    String wtBranch,
    String base,
    String repoRoot,
  ) {
    return 'Merge $wtBranch into $base in $repoRoot. The main repository must be clean and checked out on $base; conflicts are rejected before touching it.';
  }

  @override
  String get reviewTabMerge => 'Merge';

  @override
  String get reviewTabNoFilesChangedInThis => 'No files changed in this turn';

  @override
  String get reviewTabNoFileChangesInThis => 'No file changes in this session';

  @override
  String get reviewTabNoUncommittedChanges => 'No uncommitted changes';

  @override
  String get reviewTabSwitchScopeAboveOrReview =>
      'Switch scope above, or review changes in another scope.';

  @override
  String reviewTabViewUncommitted(String worktreeDirtyCount) {
    return 'View uncommitted ($worktreeDirtyCount)';
  }

  @override
  String get reviewTabAddCommentToChat => 'Add comment to chat';

  @override
  String get reviewTabNoUncommittedChangesToCommit =>
      'No uncommitted changes to commit';

  @override
  String get reviewTabCommitChanges => 'Commit changes';

  @override
  String get reviewTabThisTurn => 'This turn';

  @override
  String get reviewTabSession => 'Session';

  @override
  String get reviewTabUncommitted => 'Uncommitted';

  @override
  String get reviewTabSnapshotHistory => 'Snapshot history';

  @override
  String get reviewTabNoSnapshots => 'No snapshots';

  @override
  String get reviewTabSnapshotIdCopied => 'Snapshot ID copied';

  @override
  String get reviewTabWidenThePanel560pxTo =>
      'Widen the panel (≥ 560px) to use split diff';

  @override
  String get reviewTabDiffOutputWasTruncated1 =>
      'Diff output was truncated (1 MB limit). Review the rest in your editor or narrow the scope.';

  @override
  String reviewTabUntrackedFiles(String untrackedpathsLength) {
    return 'Untracked files ($untrackedpathsLength)';
  }

  @override
  String get reviewTabSendToChat => 'Send to chat';

  @override
  String get reviewTabFileActions => 'File actions';

  @override
  String get reviewTabRevertFileToSnapshot => 'Revert file to snapshot';

  @override
  String get reviewTabCopyFileDiff => 'Copy file diff';

  @override
  String get reviewTabAddReviewComment => 'Add review comment';

  @override
  String get reviewTabPreviewFile => 'Preview file';

  @override
  String get reviewTabFileDiffCopied => 'File diff copied';

  @override
  String get inspFileViewerFileNotFoundOnDisk => 'File not found on disk';

  @override
  String get inspFileViewerDiscardUnsavedChanges => 'Discard unsaved changes?';

  @override
  String inspFileViewerYouHaveUnsavedEditsIn(String relativePath) {
    return 'You have unsaved edits in \"$relativePath\".';
  }

  @override
  String get inspFileViewerDiscard => 'Discard';

  @override
  String get inspFileViewerFileSaved => 'File saved';

  @override
  String inspFileViewerSaveFailed(String e) {
    return 'Save failed: $e';
  }

  @override
  String get inspFileViewerBackToFiles => 'Back to files';

  @override
  String get inspFileViewerEditInline => 'Edit inline';

  @override
  String get inspFileViewerOpenInDialog => 'Open in dialog';

  @override
  String get inspFileViewerPreviewTruncatedAt200Kb =>
      'Preview truncated at 200 KB (read-only)';

  @override
  String get inspPreviewTabOnlyHttpAndHttpsUrls =>
      'Only http:// and https:// URLs are supported in Preview.';

  @override
  String get inspPreviewTabBack => 'Back';

  @override
  String get inspPreviewTabForward => 'Forward';

  @override
  String get inspPreviewTabHttpLocalhost3000 => 'http://localhost:3000';

  @override
  String get inspPreviewTabCopyUrl => 'Copy URL';

  @override
  String get inspPreviewTabOpenInExternalBrowser => 'Open in external browser';

  @override
  String get inspPreviewTabDismiss => 'Dismiss';

  @override
  String get inspPreviewTabPreviewUnavailable => 'Preview unavailable';

  @override
  String get inspPreviewTabEmbeddedWebviewIsAvailableIn =>
      'Embedded WebView is available in the macOS desktop app.';

  @override
  String get inspPreviewTabPreviewALiveAppOr => 'Preview a live app or URL';

  @override
  String get inspPreviewTabEnterAUrlAboveOr =>
      'Enter a URL above or start a dev server in the Terminal tab.';

  @override
  String get inspShellNewTab => 'New tab';

  @override
  String get inspShellCloseTab => 'Close tab';

  @override
  String get inspTabSpecNewTab => 'New Tab';

  @override
  String get inspTabSpecReview => 'Review';

  @override
  String get inspTabSpecTerminal => 'Terminal';

  @override
  String get inspTabSpecBrowser => 'Browser';

  @override
  String get inspTerminalTabShell => 'Shell';

  @override
  String get inspTerminalTabAgents => 'Agents';

  @override
  String get inspTerminalTabNoActiveSession => 'No active session';

  @override
  String get inspTerminalTabSelectASessionToView =>
      'Select a session to view subagent runs.';

  @override
  String get inspTerminalTabFailedToLoadSubagents => 'Failed to load subagents';

  @override
  String get inspTerminalTabNoSubagentRunsYet => 'No subagent runs yet';

  @override
  String get inspTerminalTabParallelAndDelegatedSubagentRuns =>
      'Parallel and delegated subagent runs for this session will appear here.';

  @override
  String get inspTerminalTabStartedNewShellSession =>
      'Started new shell session';

  @override
  String get inspTerminalTabNoActiveSession2 => 'No active session';

  @override
  String get inspTerminalTabSelectASessionToOpen =>
      'Select a session to open an interactive shell.';

  @override
  String get inspTerminalTabConnectingShell => 'Connecting shell…';

  @override
  String get inspTerminalTabExited => 'exited';

  @override
  String get inspTerminalTabClearTerminal => 'Clear terminal';

  @override
  String get inspTerminalTabNewRestartShell => 'New / restart shell';

  @override
  String get interactionDockActionRequiresYourApproval =>
      'Action requires your approval';

  @override
  String get interactionDockAllow => 'allow';

  @override
  String get interactionDockAlways => 'always';

  @override
  String get interactionDockDeny => 'deny';

  @override
  String get interactionDockCardsCopied => 'Copied';

  @override
  String get interactionDockCardsCopyResource => 'Copy resource';

  @override
  String get interactionDockCardsRiskExecDelete => 'Risk: exec/delete';

  @override
  String get interactionDockCardsRiskNetwork => 'Risk: network';

  @override
  String get interactionDockCardsRiskWrite => 'Risk: write';

  @override
  String get interactionDockCardsRiskReview => 'Risk: review';

  @override
  String get interactionDockCardsReason => 'Reason';

  @override
  String get interactionDockCardsSingleChoice => 'Single choice';

  @override
  String get interactionDockCardsMultiSelect => 'Multi-select';

  @override
  String get keyboardShortcutsDlgSearchInConversation =>
      'Search in conversation';

  @override
  String get keyboardShortcutsDlgInspectorNewTabReviewTermina =>
      'Inspector: New Tab / Review / Terminal / Files / Browser';

  @override
  String get keyboardShortcutsDlgToggleInspector => 'Toggle inspector';

  @override
  String get keyboardShortcutsDlgGlobalQuickComposer => 'Global quick composer';

  @override
  String get keyboardShortcutsDlgAllowTheFirstPendingApproval =>
      'Allow the first pending approval';

  @override
  String get keyboardShortcutsDlgAlwaysAllowTheFirstPending =>
      'Always allow the first pending approval';

  @override
  String get keyboardShortcutsDlgDenyTheFirstPendingApproval =>
      'Deny the first pending approval';

  @override
  String get keyboardShortcutsDlgShortcutHelp => 'Shortcut help';

  @override
  String get keyboardShortcutsDlgKeyboardShortcuts => 'Keyboard shortcuts';

  @override
  String get mermaidPreviewMermaidPreviewSupportsFlowchartGra =>
      'Mermaid preview supports flowchart/graph diagrams. Showing source only.';

  @override
  String get mermaidPreviewMermaidFlowchartPreview =>
      'Mermaid flowchart preview';

  @override
  String get newSessionDlgWorkspacePathIsRequired =>
      'Workspace path is required';

  @override
  String get newSessionDlgWorkspace => 'Workspace';

  @override
  String get newSessionDlgWorktreeIsolation => 'Worktree isolation';

  @override
  String get newSessionDlgSeparateGitBranchDirectory =>
      'Separate git branch & directory';

  @override
  String get newSessionDlgPreset => 'Preset';

  @override
  String get newSessionDlgApprovalRequiredActionsAreRejected =>
      'Approval-required actions are rejected without prompting.';

  @override
  String get newSessionDlgSensitiveActionsAskForConfirmation =>
      'Sensitive actions ask for confirmation.';

  @override
  String get newSessionDlgDeny => 'Deny';

  @override
  String get newSessionDlgMoreOptions => 'More options';

  @override
  String get newSessionDlgExecutionMode => 'Execution mode';

  @override
  String get newSessionDlgSimulateWithoutModifyingFiles =>
      'Simulate without modifying files';

  @override
  String get newSessionDlgReplayRecordedFixtures => 'Replay recorded fixtures';

  @override
  String get newSessionDlgModel => 'Model';

  @override
  String get newSessionDlgReasoning => 'Reasoning';

  @override
  String get newSessionDlgInitialPromptOptional => 'Initial prompt (optional)';

  @override
  String get newSessionDlgDescribeTheTaskOrStart =>
      'Describe the task, or start with /skill-name…';

  @override
  String get sessionErrorCardModelResponseTimedOut =>
      'Model response timed out';

  @override
  String get sessionErrorCardHostConnectionLost => 'Host connection lost';

  @override
  String get sessionErrorCardConnectionIssue => 'Connection issue';

  @override
  String get sessionErrorCardTheModelStreamStoppedResponding =>
      'The model stream stopped responding. Your conversation is preserved.';

  @override
  String get sessionErrorCardTheDesktopAppCannotReach =>
      'The desktop app cannot reach ruyi-host. Check that the host is running.';

  @override
  String get sessionErrorCardThisRequestCouldNotFinish =>
      'This request could not finish. Retry or switch models.';

  @override
  String get sessionErrorCardTechnicalDetails => 'Technical details';

  @override
  String get sessionErrorCardCheckHostConnection => 'Check host connection';

  @override
  String get sessionErrorCardSwitchModel => 'Switch model';

  @override
  String get sessionMarkdownExportSelectASessionFirst =>
      'Select a session first';

  @override
  String get sessionMarkdownExportSessionReportExportedToMark =>
      'Session report exported to Markdown';

  @override
  String get sessionOverviewPnlSkillsMcp => 'Skills & MCP';

  @override
  String get sessionOverviewPnlNoSkillsUsedOrMcp =>
      'No skills used or MCP connected yet';

  @override
  String get sessionOverviewPnlContextUsage => 'Context usage';

  @override
  String sessionOverviewPnlTotal(String totalTokens) {
    return ' · total $totalTokens';
  }

  @override
  String get sessionOverviewPnlTurnActivity => 'Turn activity';

  @override
  String get sessionOverviewPnlEachBarIsOneTurn =>
      'Each bar is one turn; height is token usage; colors split cache read, new input, and output.';

  @override
  String get sessionOverviewPnlTimeline => 'Timeline';

  @override
  String get sessionOverviewPnlNewInput => 'New input';

  @override
  String get sessionOverviewPnlTools => 'tools';

  @override
  String get sessionOverviewPnlSkills => 'skills';

  @override
  String get sessionOverviewPnlTurns => 'turns';

  @override
  String sessionOverviewPnlTurnTok(String turnIndex, String compactTotal) {
    return 'Turn $turnIndex · $compactTotal tok';
  }

  @override
  String sessionOverviewPnlCache(String c) {
    return 'cache $c';
  }

  @override
  String sessionOverviewPnlIn(String i) {
    return 'in $i';
  }

  @override
  String sessionOverviewPnlOut(String o) {
    return 'out $o';
  }

  @override
  String sessionOverviewPnlEffects(String effectCount) {
    return '$effectCount effects';
  }

  @override
  String get sessionOverviewPnlExecutionTrace => 'Execution Trace';

  @override
  String get sessionOverviewPnlNoTurnTraceRecordedYet =>
      'No turn trace recorded yet.';

  @override
  String get sessionOverviewPnlCache2 => 'cache';

  @override
  String get sbAlsoRemoveWorktree => 'Also remove worktree';

  @override
  String get sbRefusedWhileItHasUncommitted =>
      'Refused while it has uncommitted changes';

  @override
  String get sbSessionTitle => 'Session title';

  @override
  String get sbNewWorktreeSession => 'New Worktree session…';

  @override
  String get sbFiltersTheSessionListOnly =>
      'Filters the session list only; press ⌘K for global search';

  @override
  String get sbRunning => 'Running';

  @override
  String get sbUnread => 'Unread';

  @override
  String get sbNoRunningSessions => 'No running sessions';

  @override
  String get sbNoUnreadSessions => 'No unread sessions';

  @override
  String get sbClearFilters => 'Clear filters';

  @override
  String get sbShowAll => 'Show all';

  @override
  String get sbsUnpin => 'Unpin';

  @override
  String get sbsPin => 'Pin';

  @override
  String get tlCardItemSubagentFailed => 'Subagent failed';

  @override
  String get tlCardItemSubagent => 'Subagent';

  @override
  String get tlCardItemSubagentTrace => 'SUBAGENT TRACE';

  @override
  String tlCardItemTurnStarted(String arg1) {
    return 'Turn $arg1 started';
  }

  @override
  String tlCardItemContextCompacted(String strategy) {
    return 'Context compacted ($strategy)';
  }

  @override
  String get tlCardItemContextCompacted2 => 'Context compacted';

  @override
  String get tlCardItemCompleted => 'Completed';

  @override
  String get tlCardItemInterrupted => 'Interrupted';

  @override
  String get tlCardItemStoppedAtBudgetLimit => 'Stopped at budget limit';

  @override
  String get tlCardItemEndedWithError => 'Ended with error';

  @override
  String get tlCardItemBackgroundJobStarted => 'Background job started';

  @override
  String get tlCardItemBackgroundJobExited => 'Background job exited';

  @override
  String get tlCardItemBackgroundJobFinished => 'Background job finished';

  @override
  String tlCardItemBackgroundJobFailedExit(String exitCode) {
    return 'Background job failed (exit $exitCode)';
  }

  @override
  String get tlCardItemBackgroundJobStopped => 'Background job stopped';

  @override
  String tlCardItemBackgroundJobStopped2(String rawLabel) {
    return 'Background job stopped · $rawLabel';
  }

  @override
  String get tlCardItemQuestionAsked => 'Question asked';

  @override
  String tlCardItemQuestion(String preview) {
    return 'Question · $preview';
  }

  @override
  String get tlCardItemApprovalPolicyNeverApprovalGated =>
      'Approval policy: never (approval-gated commands are rejected)';

  @override
  String get tlCardItemApprovalPolicyAskBeforeRunning =>
      'Approval policy: ask before running commands';

  @override
  String tlCardItemStepCheckpointContinuing(String stepText) {
    return 'Step checkpoint$stepText · continuing';
  }

  @override
  String get tlCardItemNoProgress => 'no progress';

  @override
  String get tlCardItemRepeatedFailure => 'repeated failure';

  @override
  String get tlCardItemLoopGuard => 'Loop guard';

  @override
  String tlCardItemLoopGuard2(String guard) {
    return 'Loop guard · $guard';
  }

  @override
  String tlCardItemLoopGuard3(String guard, String answer) {
    return 'Loop guard · $guard · $answer';
  }

  @override
  String get tlCardItemModelOrThinkingChanged => 'model or thinking changed';

  @override
  String get tlCardItemToolSchemasChanged => 'tool schemas changed';

  @override
  String get tlCardItemContextCompacted3 => 'context compacted';

  @override
  String get tlCardItemReasoningReplayRepaired => 'reasoning replay repaired';

  @override
  String get tlCardItemHistoryReverted => 'history reverted';

  @override
  String get tlCardItemFirstRequest => 'first request';

  @override
  String get tlCardItemNewCacheSeries => 'New cache series';

  @override
  String get tlCardItemRequestPrefixChanged => 'request prefix changed';

  @override
  String tlCardItemRequestSeries(String seriesReasonLabel) {
    return 'Request series · $seriesReasonLabel';
  }

  @override
  String get tlCardItemRequestSeries2 => 'Request series';

  @override
  String tlCardItemFirstRequestCacheNA(String inputTokens) {
    return 'first request $inputTokens · cache n/a';
  }

  @override
  String tlCardItemHeaderChangesStartANew(
    String inputTokens,
    String cacheReadTokens,
    String inputTokens2,
  ) {
    return 'Header changes start a new request series. Actual prompt-cache reuse is measured from provider usage: first request $inputTokens input, $cacheReadTokens cached, $inputTokens2 uncached.';
  }

  @override
  String tlCardItemHeaderChangesStartANew2(String inputTokens) {
    return 'Header changes start a new request series. First request: $inputTokens input; provider did not report cache usage.';
  }

  @override
  String get tlCardItemCompactionSummary => 'Compaction summary';

  @override
  String get tlCardItemDenied => 'Denied';

  @override
  String get tlCardItemAllowed => 'Allowed';

  @override
  String get tlCardItemCancelled => 'Cancelled';

  @override
  String get tlCardItemPending => 'Pending';

  @override
  String get tlCardItemArgs => 'ARGS';

  @override
  String get tlCardItemDeniedByApprovalPolicyThe =>
      'Denied by approval policy; the command was not run.';

  @override
  String get tlCardItemDetails => 'Details';

  @override
  String get tlCardItemError => 'ERROR';

  @override
  String get tlCardItemOutput => 'OUTPUT';

  @override
  String get tlCardItemNotFound => 'not found';

  @override
  String get tlCardItemStopped => 'Stopped';

  @override
  String get tlCardItemRequestTimedOut => 'Request timed out';

  @override
  String get tlCardItemApprovalBlockedThisTurn => 'Approval blocked this turn';

  @override
  String get tlCardItemVerifyFailedThisTurn => 'Verification failed';

  @override
  String get tlCardItemVerifyFailedDetail =>
      'Verification still failed after retries; this turn was not marked completed.';

  @override
  String get tlCardItemTurnBudgetExhausted => 'Turn budget exhausted';

  @override
  String get tlCardItemStepLimitReached => 'Step limit reached';

  @override
  String get tlCardItemTimeLimitReached => 'Time limit reached';

  @override
  String get tlCardItemNoProgressDetected => 'No progress detected';

  @override
  String get tlCardItemRepeatedFailureDetected => 'Repeated failure detected';

  @override
  String get tlCardItemGenerationStoppedBeforeCompletion =>
      'Generation stopped before completion.';

  @override
  String get tlCardItemTheModelTookTooLong =>
      'The model took too long to respond. Try again.';

  @override
  String tlCardItemCurrentApprovalPolicyIsAuto(String approvalCount) {
    return 'Current approval policy is auto-deny, so $approvalCount approval-required action(s) were not executed. Switch to Ask and retry.';
  }

  @override
  String tlCardItemActionSWereRejectedAnd(String approvalCount) {
    return '$approvalCount action(s) were rejected and not executed. Confirm permissions before retrying.';
  }

  @override
  String get tlCardItemEffectiveTokensExceededTheTurn =>
      'Effective tokens exceeded the turn budget, so execution stopped. Completed work is kept; narrow the task or send “continue” for another turn.';

  @override
  String get tlCardItemThisTurnReachedTheStep =>
      'This turn reached the step limit and paused. Completed work is kept; send “continue” for another turn.';

  @override
  String get tlCardItemThisTurnReachedTheTime =>
      'This turn reached the time limit and paused. Send “continue” to keep going in a new turn.';

  @override
  String get tlCardItemSwitchToAsk => 'Switch to Ask';

  @override
  String get tlCardItemHideDetails => 'Hide details';

  @override
  String get tlCardItemPlan => 'Plan';

  @override
  String get tlCardItemApproveToSwitchToBuild =>
      'Approve to switch to Build and continue automatically.';

  @override
  String get tlCardItemApproving => 'Approving…';

  @override
  String get tlCardItemApproveBuild => 'Approve & build';

  @override
  String get tlCardItemPreEditSnapshot => 'Pre-edit snapshot';

  @override
  String get tlCardItemPostEditSnapshot => 'Post-edit snapshot';

  @override
  String get tlCardItemSnapshot => 'Snapshot';

  @override
  String get tlCardItemModelCall => 'Model call';

  @override
  String get tlCardItemWorkspaceCheck => 'Workspace check';

  @override
  String tlCardItemIn(String inputTokens) {
    return 'in $inputTokens';
  }

  @override
  String tlCardItemOut(String outputTokens) {
    return 'out $outputTokens';
  }

  @override
  String tlCardItemCache(String round) {
    return '$round% cache';
  }

  @override
  String get tlListChromeGoalCompleted => 'Goal completed';

  @override
  String get tlListChromeGoalPaused => 'Goal paused';

  @override
  String get tlListChromeGoalInProgress => 'Goal in progress';

  @override
  String tlListChromeRounds(String rounds) {
    return 'rounds $rounds';
  }

  @override
  String get tlListChromeResuming => 'Resuming…';

  @override
  String get tlListChromeResumeGoal => 'Resume goal';

  @override
  String get tlListChromePausing => 'Pausing…';

  @override
  String get tlListChromePauseGoal => 'Pause goal';

  @override
  String get tlListChromeStopping => 'Stopping…';

  @override
  String get tlListChromeStopGoal => 'Stop goal';

  @override
  String get tlListChromeLoadingEarlierEvents => 'Loading earlier events…';

  @override
  String get tlListChromeLoadEarlierEvents => 'Load earlier events';

  @override
  String get tlMarkdownDisableLineWrap => 'Disable line wrap';

  @override
  String get tlMarkdownWrapLongLines => 'Wrap long lines';

  @override
  String get tlMarkdownWrap => 'Wrap';

  @override
  String get tlMarkdownShiftScrollOrDragThe =>
      'Shift+scroll or drag the scrollbar to pan';

  @override
  String get tlPaneExplainThisRepo => 'Explain this repo';

  @override
  String get tlPaneExplainTheStructureOfThis =>
      'Explain the structure of this repository and its key entry points.';

  @override
  String get tlPaneReviewUncommittedChanges => 'Review uncommitted changes';

  @override
  String get tlPaneReviewTheUncommittedChangesIn =>
      'Review the uncommitted changes in this workspace and call out risks.';

  @override
  String get tlPaneRunTestsAndDiagnose => 'Run tests and diagnose';

  @override
  String get tlPaneFindTheRelevantTestCommand =>
      'Find the relevant test command, run it, and diagnose any failures.';

  @override
  String get tlPaneCommandCenter => 'Command center';

  @override
  String get tlPaneOpenWorkspace => 'Open workspace';

  @override
  String get tlPaneTipRealTurnsRunIn =>
      'Tip: real turns run in your workspace with shadow-git snapshots; use /dry-run to simulate or /replay to reuse recorded effects.';

  @override
  String tlPaneNoMessagesMatch(String searchQuery) {
    return 'No messages match \"$searchQuery\"';
  }

  @override
  String get tlPaneSearchInConversation => 'Search in conversation…';

  @override
  String get tlPanePreviousMatch => 'Previous match';

  @override
  String get tlPaneNextMatch => 'Next match';

  @override
  String get tlTailsMoreActions => 'More actions';

  @override
  String get tlTailsForkHere => 'Fork here';

  @override
  String tlTailsFailed(String errorsLength) {
    return ' · $errorsLength failed';
  }

  @override
  String tlTailsRunning(
    String step,
    String count,
    String active,
    String failSuffix,
  ) {
    return 'Running $step/$count · $active$failSuffix';
  }

  @override
  String tlTailsExecutedStepsFailed(
    String count,
    String errorsLength,
    String breakdownSuffix,
  ) {
    return 'Executed $count steps · $errorsLength failed$breakdownSuffix';
  }

  @override
  String tlTailsExecutedSteps(
    String count,
    String breakdownSuffix,
    String suffix,
  ) {
    return 'Executed $count steps$breakdownSuffix$suffix';
  }

  @override
  String get topToolbarHideAuditTrail => 'Hide audit trail';

  @override
  String get topToolbarShowAuditTrail => 'Show audit trail';

  @override
  String get trustBarCopyResponse => 'Copy response';

  @override
  String get trustBarCopyTurnSummary => 'Copy turn summary';

  @override
  String get trustBarTurnSummaryCopied => 'Turn summary copied';

  @override
  String get trustBarOpenTurnDiff => 'Open turn diff';

  @override
  String get trustBarRollbackToBeforeThisTurn => 'Rollback to before this turn';

  @override
  String trustBarTok(String totalTokens) {
    return '$totalTokens tok';
  }

  @override
  String trustBarCache(String round) {
    return 'Cache $round%';
  }

  @override
  String get trustBarCacheNA => 'Cache n/a';

  @override
  String get trustBarVerifyPassed => 'Verified';

  @override
  String get trustBarVerifyFailed => 'Verify failed';

  @override
  String get trustBarVerifyStale => 'Verify stale';

  @override
  String get trustBarRollbackWorkspace => 'Rollback workspace?';

  @override
  String trustBarThisStagesARevertOf(String snapshotId) {
    return 'This stages a revert of workspace files to snapshot $snapshotId. You can review and commit or cancel the revert before it finalizes.';
  }

  @override
  String get trustBarStageRollback => 'Stage rollback';

  @override
  String trustBarThisStagesARevertTo(String seq) {
    return 'This stages a revert to event #$seq. You can review and commit or cancel before it finalizes.';
  }

  @override
  String trustBarTurn(String turnIndex) {
    return 'Turn $turnIndex';
  }

  @override
  String trustBarInputOutput(String arg1, String arg2) {
    return 'Input $arg1 · Output $arg2';
  }

  @override
  String trustBarCache2(String arg1) {
    return 'Cache $arg1%';
  }

  @override
  String get trustBarCacheNotReportedByProvider =>
      'Cache not reported by provider';

  @override
  String trustBarDurationS(String arg1) {
    return 'Duration ${arg1}s';
  }

  @override
  String trustBarSnapshot(String snapshotId) {
    return 'Snapshot $snapshotId';
  }

  @override
  String get wbBannersReal => 'Real';

  @override
  String get wbBannersExecutionModeRealAppliesChanges =>
      'Execution mode: real applies changes, dry-run simulates effects, replay reuses recorded outcomes.';

  @override
  String get wbBannersReconnecting => 'Reconnecting';

  @override
  String worktreeBranchBadgeDirty(String worktreeBranch, String changedCount) {
    return '$worktreeBranch · $changedCount dirty';
  }

  @override
  String worktreeBranchBadgeWorktreeBranchUncommittedChan(
    String worktreeBranch,
  ) {
    return 'Worktree branch: $worktreeBranch (uncommitted changes)';
  }

  @override
  String worktreeBranchBadgeWorktreeBranch(String worktreeBranch) {
    return 'Worktree branch: $worktreeBranch';
  }

  @override
  String hooksLastFailure(String eventName, String error) {
    return 'Last failure: $eventName · $error';
  }

  @override
  String get settingsKernelOk => 'ok';

  @override
  String get settingsKernelMissing => 'missing';

  @override
  String settingsHealthSummary(
    String version,
    String kernelState,
    String sessionsCount,
    String blobCount,
    String capSuffix,
  ) {
    return 'host $version · kernel $kernelState · $sessionsCount sessions · $blobCount blobs$capSuffix';
  }

  @override
  String get cmddlgHideAuditTrail => 'Hide audit trail';

  @override
  String get cmddlgShowAuditTrail => 'Show audit trail';

  @override
  String get cmpCacheNotReported => 'n/a';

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
    return 'Turns: $turnsCount · Steps: $stepsCount · $tpsText\nIn: $inputTokens · Out: $outputTokens · Cache: $cacheReadTokens ($cacheText)\nContext: $contextTokens / $contextLimit ($usagePct%) · Cost: \$$costText';
  }

  @override
  String cmpctrlRemoteAuthority(String authority) {
    return 'Remote · $authority';
  }

  @override
  String reviewTabMergeIntoBranch(String branch) {
    return 'Merge into $branch';
  }

  @override
  String get reviewTabBaseBranchFallback => 'base';

  @override
  String reviewTabCommentsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count review comments',
      one: '1 review comment',
    );
    return '$_temp0';
  }

  @override
  String inspTerminalRunsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count runs',
      one: '1 run',
    );
    return '$_temp0';
  }

  @override
  String tlCardItemStepsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count steps',
      one: '1 step',
    );
    return '$_temp0';
  }

  @override
  String tlCardItemToolCallsCount(int count) {
    String _temp0 = intl.Intl.pluralLogic(
      count,
      locale: localeName,
      other: '$count tools',
      one: '1 tool',
    );
    return '$_temp0';
  }

  @override
  String tlCardItemFirstRequestUncached(String input, String uncached) {
    return 'first request $input · uncached $uncached';
  }

  @override
  String tlCardItemFirstRequestUncachedHit(
    String input,
    String uncached,
    String hit,
  ) {
    return 'first request $input · uncached $uncached · $hit% hit';
  }

  @override
  String get subagentCreateTitle => 'New subagent';

  @override
  String get subagentEditTitle => 'Edit subagent';

  @override
  String get subagentDeleteTitle => 'Delete subagent?';

  @override
  String subagentDeleteConfirm(String name) {
    return 'This removes user subagent $name from ~/.ruyi/subagents. Workspace files are not affected.';
  }

  @override
  String get subagentSaved => 'Subagent saved';

  @override
  String get subagentDeleted => 'Subagent deleted';

  @override
  String get subagentWorkspaceReadOnly => 'Workspace manifest (read-only)';

  @override
  String get subagentManageHint =>
      'User manifests in ~/.ruyi/subagents can be created, edited and deleted here. Workspace .ruyi/subagents entries are read-only.';

  @override
  String get subagentSystemPromptLabel => 'System prompt';

  @override
  String get subagentSystemPromptRequired => 'System prompt must not be empty';

  @override
  String get subagentAllowedTools => 'Allowed tools';

  @override
  String get subagentReadonlyLabel =>
      'Read-only (only read, lsp, question tools)';

  @override
  String get subagentMaxStepsLabel => 'maxSteps (0–64)';

  @override
  String get subagentMaxStepsHardHint => '0 = default steps; hard max 64';

  @override
  String get subagentMaxStepsInvalid =>
      'maxSteps must be an integer between 0 and 64';

  @override
  String get subagentReadonlyToolsError =>
      'Read-only subagents can only allow read, lsp, and question tools';

  @override
  String get teamsTitle => 'Teams';

  @override
  String get teamsNewTeam => 'New Team';

  @override
  String get teamsEmptyTitle => 'No teams yet';

  @override
  String get teamsEmptyHint =>
      'Create a team to coordinate sessions, tasks, and messages.';

  @override
  String get teamsSelectHint =>
      'Select a team to view tasks, messages, and members.';

  @override
  String get teamsLoadFailed => 'Failed to load teams';

  @override
  String get teamsDetailLoadFailed => 'Failed to load team details';

  @override
  String teamsActionFailed(String error) {
    return 'Team action failed: $error';
  }

  @override
  String get teamsToggleAutoRefresh => 'Toggle automatic refresh';

  @override
  String get teamsTabTasks => 'Tasks';

  @override
  String get teamsTabMessages => 'Messages';

  @override
  String get teamsTabMembers => 'Members';

  @override
  String get teamsFilterAll => 'All';

  @override
  String get teamsStatusOpen => 'Open';

  @override
  String get teamsStatusClaimed => 'Claimed';

  @override
  String get teamsStatusCompleted => 'Completed';

  @override
  String get teamsStatusFailed => 'Failed';

  @override
  String get teamsNewTask => 'New Task';

  @override
  String get teamsTaskTitleLabel => 'Task title';

  @override
  String get teamsDescriptionLabel => 'Description (optional)';

  @override
  String get teamsTaskTitleRequired => 'Title must not be empty';

  @override
  String get teamsCreatorLabel => 'Creator session';

  @override
  String get teamsEmptyTasks => 'No tasks match this filter';

  @override
  String get teamsClaimAction => 'Claim';

  @override
  String get teamsClaimSessionLabel => 'Claim with session';

  @override
  String get teamsCompleteAction => 'Complete';

  @override
  String get teamsFailAction => 'Mark Failed';

  @override
  String get teamsSummaryLabel => 'Summary (optional)';

  @override
  String get teamsFailReasonLabel => 'Failure reason (optional)';

  @override
  String teamsOwnerLabel(String sessionId) {
    return 'Owner: $sessionId';
  }

  @override
  String get teamsBroadcast => 'Broadcast';

  @override
  String get teamsMessageHint => 'Write a message…';

  @override
  String get teamsSendAction => 'Send';

  @override
  String get teamsEmptyMessages => 'No messages yet';

  @override
  String get teamsFromLabel => 'From';

  @override
  String get teamsToLabel => 'To';

  @override
  String get teamsAddMember => 'Add Member';

  @override
  String get teamsSessionIdLabel => 'Session ID';

  @override
  String get teamsRoleLabel => 'Role';

  @override
  String get teamsSessionIdRequired => 'Session ID must not be empty';

  @override
  String get teamsMemberAlreadyExists =>
      'This session is already a team member';

  @override
  String get teamsEmptyMembers => 'No members yet';

  @override
  String teamsMemberCount(int count) {
    return '$count members';
  }

  @override
  String get teamsTeamNameLabel => 'Team name';

  @override
  String get teamsTeamNameRequired => 'Team name must not be empty';

  @override
  String get teamsOwnerSessionLabel => 'Owner session';

  @override
  String get planExitApprovalTitle => 'Approve plan and start building';

  @override
  String get planApprovedNotice => 'Plan approved · switched to build';

  @override
  String get reviewTabRevertHunk => 'Revert hunk';
}
