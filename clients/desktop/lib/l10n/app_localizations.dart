import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_en.dart';
import 'app_localizations_zh.dart';

// ignore_for_file: type=lint

/// Callers can lookup localized strings with an instance of AppLocalizations
/// returned by `AppLocalizations.of(context)`.
///
/// Applications need to include `AppLocalizations.delegate()` in their app's
/// `localizationDelegates` list, and the locales they support in the app's
/// `supportedLocales` list. For example:
///
/// ```dart
/// import 'l10n/app_localizations.dart';
///
/// return MaterialApp(
///   localizationsDelegates: AppLocalizations.localizationsDelegates,
///   supportedLocales: AppLocalizations.supportedLocales,
///   home: MyApplicationHome(),
/// );
/// ```
///
/// ## Update pubspec.yaml
///
/// Please make sure to update your pubspec.yaml to include the following
/// packages:
///
/// ```yaml
/// dependencies:
///   # Internationalization support.
///   flutter_localizations:
///     sdk: flutter
///   intl: any # Use the pinned version from flutter_localizations
///
///   # Rest of dependencies
/// ```
///
/// ## iOS Applications
///
/// iOS applications define key application metadata, including supported
/// locales, in an Info.plist file that is built into the application bundle.
/// To configure the locales supported by your app, you’ll need to edit this
/// file.
///
/// First, open your project’s ios/Runner.xcworkspace Xcode workspace file.
/// Then, in the Project Navigator, open the Info.plist file under the Runner
/// project’s Runner folder.
///
/// Next, select the Information Property List item, select Add Item from the
/// Editor menu, then select Localizations from the pop-up menu.
///
/// Select and expand the newly-created Localizations item then, for each
/// locale your application supports, add a new item and select the locale
/// you wish to add from the pop-up menu in the Value field. This list should
/// be consistent with the languages listed in the AppLocalizations.supportedLocales
/// property.
abstract class AppLocalizations {
  AppLocalizations(String locale)
    : localeName = intl.Intl.canonicalizedLocale(locale.toString());

  final String localeName;

  static AppLocalizations? of(BuildContext context) {
    return Localizations.of<AppLocalizations>(context, AppLocalizations);
  }

  static const LocalizationsDelegate<AppLocalizations> delegate =
      _AppLocalizationsDelegate();

  /// A list of this localizations delegate along with the default localizations
  /// delegates.
  ///
  /// Returns a list of localizations delegates containing this delegate along with
  /// GlobalMaterialLocalizations.delegates.
  ///
  /// Additional delegates can be added by appending to this list in
  /// MaterialApp. This list does not have to be used at all if a custom list
  /// of delegates is preferred or required.
  static const List<LocalizationsDelegate<dynamic>> localizationsDelegates =
      <LocalizationsDelegate<dynamic>>[
        delegate,
        ...GlobalMaterialLocalizations.delegates,
      ];

  /// A list of this localizations delegate's supported locales.
  static const List<Locale> supportedLocales = <Locale>[
    Locale('en'),
    Locale('zh'),
  ];

  /// No description provided for @appTitle.
  ///
  /// In en, this message translates to:
  /// **'ruyi'**
  String get appTitle;

  /// No description provided for @menuFile.
  ///
  /// In en, this message translates to:
  /// **'File'**
  String get menuFile;

  /// No description provided for @menuSession.
  ///
  /// In en, this message translates to:
  /// **'Session'**
  String get menuSession;

  /// No description provided for @newSession.
  ///
  /// In en, this message translates to:
  /// **'New Session'**
  String get newSession;

  /// No description provided for @newRealSession.
  ///
  /// In en, this message translates to:
  /// **'New Real Session'**
  String get newRealSession;

  /// No description provided for @newDryRunSession.
  ///
  /// In en, this message translates to:
  /// **'New Dry-Run Session'**
  String get newDryRunSession;

  /// No description provided for @openWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Open Workspace…'**
  String get openWorkspace;

  /// No description provided for @providerKeysMenu.
  ///
  /// In en, this message translates to:
  /// **'Provider Keys…'**
  String get providerKeysMenu;

  /// No description provided for @preferencesMenu.
  ///
  /// In en, this message translates to:
  /// **'Appearance & Language…'**
  String get preferencesMenu;

  /// No description provided for @commandPaletteMenu.
  ///
  /// In en, this message translates to:
  /// **'Command Palette…'**
  String get commandPaletteMenu;

  /// No description provided for @compactContext.
  ///
  /// In en, this message translates to:
  /// **'Compact Context'**
  String get compactContext;

  /// No description provided for @interruptTurn.
  ///
  /// In en, this message translates to:
  /// **'Interrupt Turn'**
  String get interruptTurn;

  /// No description provided for @toggleSidebar.
  ///
  /// In en, this message translates to:
  /// **'Toggle Sidebar'**
  String get toggleSidebar;

  /// No description provided for @toggleInspector.
  ///
  /// In en, this message translates to:
  /// **'Toggle Inspector'**
  String get toggleInspector;

  /// No description provided for @hideSidebar.
  ///
  /// In en, this message translates to:
  /// **'Hide Sidebar'**
  String get hideSidebar;

  /// No description provided for @showSidebar.
  ///
  /// In en, this message translates to:
  /// **'Show Sidebar'**
  String get showSidebar;

  /// No description provided for @previousSession.
  ///
  /// In en, this message translates to:
  /// **'Previous Session'**
  String get previousSession;

  /// No description provided for @nextSession.
  ///
  /// In en, this message translates to:
  /// **'Next Session'**
  String get nextSession;

  /// No description provided for @sessionActions.
  ///
  /// In en, this message translates to:
  /// **'Session actions'**
  String get sessionActions;

  /// No description provided for @resume.
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// No description provided for @fork.
  ///
  /// In en, this message translates to:
  /// **'Fork'**
  String get fork;

  /// No description provided for @forkSession.
  ///
  /// In en, this message translates to:
  /// **'Fork Session'**
  String get forkSession;

  /// No description provided for @archive.
  ///
  /// In en, this message translates to:
  /// **'Archive'**
  String get archive;

  /// No description provided for @unarchive.
  ///
  /// In en, this message translates to:
  /// **'Unarchive'**
  String get unarchive;

  /// No description provided for @exportJsonl.
  ///
  /// In en, this message translates to:
  /// **'Export JSONL…'**
  String get exportJsonl;

  /// No description provided for @exportOtlp.
  ///
  /// In en, this message translates to:
  /// **'Export OTLP Traces…'**
  String get exportOtlp;

  /// No description provided for @revealInFinder.
  ///
  /// In en, this message translates to:
  /// **'Reveal in Finder'**
  String get revealInFinder;

  /// No description provided for @deleteAction.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get deleteAction;

  /// No description provided for @cancel.
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// No description provided for @saveAndReload.
  ///
  /// In en, this message translates to:
  /// **'Save & Reload'**
  String get saveAndReload;

  /// No description provided for @saving.
  ///
  /// In en, this message translates to:
  /// **'Saving…'**
  String get saving;

  /// No description provided for @startingHost.
  ///
  /// In en, this message translates to:
  /// **'Starting…'**
  String get startingHost;

  /// No description provided for @disconnected.
  ///
  /// In en, this message translates to:
  /// **'Disconnected'**
  String get disconnected;

  /// No description provided for @localLabel.
  ///
  /// In en, this message translates to:
  /// **'Local'**
  String get localLabel;

  /// No description provided for @remoteLabel.
  ///
  /// In en, this message translates to:
  /// **'Remote'**
  String get remoteLabel;

  /// No description provided for @offlineLabel.
  ///
  /// In en, this message translates to:
  /// **'Offline'**
  String get offlineLabel;

  /// No description provided for @providerApiKeys.
  ///
  /// In en, this message translates to:
  /// **'Provider API Keys'**
  String get providerApiKeys;

  /// No description provided for @hostConnection.
  ///
  /// In en, this message translates to:
  /// **'Host Connection'**
  String get hostConnection;

  /// No description provided for @missingAuthBanner.
  ///
  /// In en, this message translates to:
  /// **'No API key configured for {providerName}. Configure or test it in Settings / Provider Keys (~/.ruyi/auth.json) to run real turns.'**
  String missingAuthBanner(String providerName);

  /// No description provided for @configureKey.
  ///
  /// In en, this message translates to:
  /// **'Configure Key'**
  String get configureKey;

  /// No description provided for @search.
  ///
  /// In en, this message translates to:
  /// **'Search'**
  String get search;

  /// No description provided for @hideSearch.
  ///
  /// In en, this message translates to:
  /// **'Hide Search'**
  String get hideSearch;

  /// No description provided for @filterSessionsHint.
  ///
  /// In en, this message translates to:
  /// **'Filter sessions…'**
  String get filterSessionsHint;

  /// No description provided for @workspaces.
  ///
  /// In en, this message translates to:
  /// **'Workspaces'**
  String get workspaces;

  /// No description provided for @archived.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get archived;

  /// No description provided for @archivedOn.
  ///
  /// In en, this message translates to:
  /// **'Archived'**
  String get archivedOn;

  /// No description provided for @noSessionsYet.
  ///
  /// In en, this message translates to:
  /// **'No sessions yet'**
  String get noSessionsYet;

  /// No description provided for @deleteSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete Session?'**
  String get deleteSessionTitle;

  /// No description provided for @deleteSessionBody.
  ///
  /// In en, this message translates to:
  /// **'Delete {sessionId} and its SQLite event log permanently?'**
  String deleteSessionBody(String sessionId);

  /// No description provided for @sessionsAndWorkspaces.
  ///
  /// In en, this message translates to:
  /// **'Sessions & Workspaces'**
  String get sessionsAndWorkspaces;

  /// No description provided for @overviewAndEnv.
  ///
  /// In en, this message translates to:
  /// **'Overview & Environment'**
  String get overviewAndEnv;

  /// No description provided for @diffAndSnapshots.
  ///
  /// In en, this message translates to:
  /// **'Diff & Snapshots'**
  String get diffAndSnapshots;

  /// No description provided for @backgroundJobs.
  ///
  /// In en, this message translates to:
  /// **'Background Jobs'**
  String get backgroundJobs;

  /// No description provided for @policyAndRules.
  ///
  /// In en, this message translates to:
  /// **'Policy & Rules'**
  String get policyAndRules;

  /// No description provided for @pendingInteractionsTooltip.
  ///
  /// In en, this message translates to:
  /// **'{count} pending approval/question'**
  String pendingInteractionsTooltip(int count);

  /// No description provided for @selectOrCreateSession.
  ///
  /// In en, this message translates to:
  /// **'Select or create a session to begin'**
  String get selectOrCreateSession;

  /// No description provided for @createSession.
  ///
  /// In en, this message translates to:
  /// **'Create Session'**
  String get createSession;

  /// No description provided for @filesChangedCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 file changed} other{{count} files changed}}'**
  String filesChangedCount(int count);

  /// No description provided for @jumpToLatest.
  ///
  /// In en, this message translates to:
  /// **'Jump to latest'**
  String get jumpToLatest;

  /// No description provided for @copy.
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copy;

  /// No description provided for @thinking.
  ///
  /// In en, this message translates to:
  /// **'Thinking…'**
  String get thinking;

  /// No description provided for @approvalRequired.
  ///
  /// In en, this message translates to:
  /// **'Approval required · {toolName} ({action})'**
  String approvalRequired(String toolName, String action);

  /// No description provided for @saveRuleLabel.
  ///
  /// In en, this message translates to:
  /// **'Save rule: {action} {resource}'**
  String saveRuleLabel(String action, String resource);

  /// No description provided for @allowOnce.
  ///
  /// In en, this message translates to:
  /// **'Allow Once'**
  String get allowOnce;

  /// No description provided for @allowAlways.
  ///
  /// In en, this message translates to:
  /// **'Allow Always'**
  String get allowAlways;

  /// No description provided for @reject.
  ///
  /// In en, this message translates to:
  /// **'Reject'**
  String get reject;

  /// No description provided for @customAnswerHint.
  ///
  /// In en, this message translates to:
  /// **'Custom answer…'**
  String get customAnswerHint;

  /// No description provided for @submit.
  ///
  /// In en, this message translates to:
  /// **'Submit'**
  String get submit;

  /// No description provided for @composerHint.
  ///
  /// In en, this message translates to:
  /// **'Ask ruyi… (⌘Enter to send)'**
  String get composerHint;

  /// No description provided for @quickActions.
  ///
  /// In en, this message translates to:
  /// **'Quick actions'**
  String get quickActions;

  /// No description provided for @presetAndPolicy.
  ///
  /// In en, this message translates to:
  /// **'Preset & Approval Policy'**
  String get presetAndPolicy;

  /// No description provided for @promptDelivery.
  ///
  /// In en, this message translates to:
  /// **'Prompt delivery'**
  String get promptDelivery;

  /// No description provided for @selectModel.
  ///
  /// In en, this message translates to:
  /// **'Select model'**
  String get selectModel;

  /// No description provided for @stopTurn.
  ///
  /// In en, this message translates to:
  /// **'Stop turn'**
  String get stopTurn;

  /// No description provided for @sendShortcut.
  ///
  /// In en, this message translates to:
  /// **'Send (⌘Enter)'**
  String get sendShortcut;

  /// No description provided for @turnsAndStepsTps.
  ///
  /// In en, this message translates to:
  /// **'{turns} {turns, plural, =1{turn} other{turns}} {steps} {steps, plural, =1{step} other{steps}} · {tps}'**
  String turnsAndStepsTps(int turns, int steps, String tps);

  /// No description provided for @tokensAndCache.
  ///
  /// In en, this message translates to:
  /// **'{totalTokens} · Cache {cachePct}%'**
  String tokensAndCache(String totalTokens, int cachePct);

  /// No description provided for @overviewTab.
  ///
  /// In en, this message translates to:
  /// **'Overview'**
  String get overviewTab;

  /// No description provided for @diffTab.
  ///
  /// In en, this message translates to:
  /// **'Diff'**
  String get diffTab;

  /// No description provided for @jobsTab.
  ///
  /// In en, this message translates to:
  /// **'Jobs'**
  String get jobsTab;

  /// No description provided for @policyTab.
  ///
  /// In en, this message translates to:
  /// **'Policy'**
  String get policyTab;

  /// No description provided for @noActiveSession.
  ///
  /// In en, this message translates to:
  /// **'No Active Session'**
  String get noActiveSession;

  /// No description provided for @runningTurn.
  ///
  /// In en, this message translates to:
  /// **'Running · Turn {turn}'**
  String runningTurn(int turn);

  /// No description provided for @turnAndStep.
  ///
  /// In en, this message translates to:
  /// **'Turn {turn} · Step {step}'**
  String turnAndStep(int turn, int step);

  /// No description provided for @createOrSelectHint.
  ///
  /// In en, this message translates to:
  /// **'Create or select a session from the sidebar to start.'**
  String get createOrSelectHint;

  /// No description provided for @readyForInstruction.
  ///
  /// In en, this message translates to:
  /// **'Ready for your next instruction.'**
  String get readyForInstruction;

  /// No description provided for @metricTurns.
  ///
  /// In en, this message translates to:
  /// **'Turns'**
  String get metricTurns;

  /// No description provided for @metricTools.
  ///
  /// In en, this message translates to:
  /// **'Tools'**
  String get metricTools;

  /// No description provided for @metricCache.
  ///
  /// In en, this message translates to:
  /// **'Cache'**
  String get metricCache;

  /// No description provided for @metricCost.
  ///
  /// In en, this message translates to:
  /// **'Cost'**
  String get metricCost;

  /// No description provided for @environmentSection.
  ///
  /// In en, this message translates to:
  /// **'Environment'**
  String get environmentSection;

  /// No description provided for @snapshotsCount.
  ///
  /// In en, this message translates to:
  /// **'{count} snapshots'**
  String snapshotsCount(int count);

  /// No description provided for @viewAll.
  ///
  /// In en, this message translates to:
  /// **'View all'**
  String get viewAll;

  /// No description provided for @noBackgroundJobs.
  ///
  /// In en, this message translates to:
  /// **'No background jobs'**
  String get noBackgroundJobs;

  /// No description provided for @artifactsAndChanges.
  ///
  /// In en, this message translates to:
  /// **'Artifacts & Changes'**
  String get artifactsAndChanges;

  /// No description provided for @openDiff.
  ///
  /// In en, this message translates to:
  /// **'Open Diff'**
  String get openDiff;

  /// No description provided for @noFileDiffsYet.
  ///
  /// In en, this message translates to:
  /// **'No file diffs loaded yet'**
  String get noFileDiffsYet;

  /// No description provided for @snapshotsRecordedHint.
  ///
  /// In en, this message translates to:
  /// **'{count} snapshot(s) recorded — open Diff tab to inspect'**
  String snapshotsRecordedHint(int count);

  /// No description provided for @hostLogs.
  ///
  /// In en, this message translates to:
  /// **'Host Logs'**
  String get hostLogs;

  /// No description provided for @stageUndo.
  ///
  /// In en, this message translates to:
  /// **'Stage Undo'**
  String get stageUndo;

  /// No description provided for @commitRevert.
  ///
  /// In en, this message translates to:
  /// **'Commit Revert'**
  String get commitRevert;

  /// No description provided for @redoCancel.
  ///
  /// In en, this message translates to:
  /// **'Redo (Cancel)'**
  String get redoCancel;

  /// No description provided for @snapshotsSection.
  ///
  /// In en, this message translates to:
  /// **'Snapshots'**
  String get snapshotsSection;

  /// No description provided for @noSnapshotsRecorded.
  ///
  /// In en, this message translates to:
  /// **'No snapshots recorded'**
  String get noSnapshotsRecorded;

  /// No description provided for @unifiedMode.
  ///
  /// In en, this message translates to:
  /// **'Unified'**
  String get unifiedMode;

  /// No description provided for @splitMode.
  ///
  /// In en, this message translates to:
  /// **'Split'**
  String get splitMode;

  /// No description provided for @allFilesCount.
  ///
  /// In en, this message translates to:
  /// **'All ({count})'**
  String allFilesCount(int count);

  /// No description provided for @noFileDifferences.
  ///
  /// In en, this message translates to:
  /// **'(no file differences)'**
  String get noFileDifferences;

  /// No description provided for @outputAction.
  ///
  /// In en, this message translates to:
  /// **'Output'**
  String get outputAction;

  /// No description provided for @killAction.
  ///
  /// In en, this message translates to:
  /// **'Kill'**
  String get killAction;

  /// No description provided for @emptyOutput.
  ///
  /// In en, this message translates to:
  /// **'(empty output)'**
  String get emptyOutput;

  /// No description provided for @refreshOutput.
  ///
  /// In en, this message translates to:
  /// **'Refresh output'**
  String get refreshOutput;

  /// No description provided for @sendStdinHint.
  ///
  /// In en, this message translates to:
  /// **'Send stdin to job…'**
  String get sendStdinHint;

  /// No description provided for @sendAction.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get sendAction;

  /// No description provided for @approvalPolicySection.
  ///
  /// In en, this message translates to:
  /// **'Approval Policy'**
  String get approvalPolicySection;

  /// No description provided for @savedRulesSection.
  ///
  /// In en, this message translates to:
  /// **'Saved Rules'**
  String get savedRulesSection;

  /// No description provided for @noSavedRules.
  ///
  /// In en, this message translates to:
  /// **'No saved rules'**
  String get noSavedRules;

  /// No description provided for @removeRule.
  ///
  /// In en, this message translates to:
  /// **'Remove rule'**
  String get removeRule;

  /// No description provided for @connectHostTitle.
  ///
  /// In en, this message translates to:
  /// **'Connect Host'**
  String get connectHostTitle;

  /// No description provided for @hostUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Host URL'**
  String get hostUrlLabel;

  /// No description provided for @bearerTokenLabel.
  ///
  /// In en, this message translates to:
  /// **'Bearer Token (optional)'**
  String get bearerTokenLabel;

  /// No description provided for @useManagedHost.
  ///
  /// In en, this message translates to:
  /// **'Use Managed Host'**
  String get useManagedHost;

  /// No description provided for @attachAction.
  ///
  /// In en, this message translates to:
  /// **'Attach'**
  String get attachAction;

  /// No description provided for @providerKeysTitle.
  ///
  /// In en, this message translates to:
  /// **'Provider Keys (auth.json)'**
  String get providerKeysTitle;

  /// No description provided for @hideKey.
  ///
  /// In en, this message translates to:
  /// **'Hide key'**
  String get hideKey;

  /// No description provided for @showKey.
  ///
  /// In en, this message translates to:
  /// **'Show key'**
  String get showKey;

  /// No description provided for @keyConfiguredEnv.
  ///
  /// In en, this message translates to:
  /// **'Configured via environment variable (optional override)'**
  String get keyConfiguredEnv;

  /// No description provided for @keyOptionalLocal.
  ///
  /// In en, this message translates to:
  /// **'Optional for local provider'**
  String get keyOptionalLocal;

  /// No description provided for @keyLeaveBlank.
  ///
  /// In en, this message translates to:
  /// **'Leave blank to remove or use env var'**
  String get keyLeaveBlank;

  /// No description provided for @commandPaletteHint.
  ///
  /// In en, this message translates to:
  /// **'Type a command or session…'**
  String get commandPaletteHint;

  /// No description provided for @openOverviewCmd.
  ///
  /// In en, this message translates to:
  /// **'Open Overview Inspector'**
  String get openOverviewCmd;

  /// No description provided for @openDiffCmd.
  ///
  /// In en, this message translates to:
  /// **'Open Diff & Snapshots'**
  String get openDiffCmd;

  /// No description provided for @openJobsCmd.
  ///
  /// In en, this message translates to:
  /// **'Open Background Jobs'**
  String get openJobsCmd;

  /// No description provided for @openPolicyCmd.
  ///
  /// In en, this message translates to:
  /// **'Open Policy & Rules'**
  String get openPolicyCmd;

  /// No description provided for @settingsTitle.
  ///
  /// In en, this message translates to:
  /// **'Appearance & Language'**
  String get settingsTitle;

  /// No description provided for @themeSection.
  ///
  /// In en, this message translates to:
  /// **'Theme'**
  String get themeSection;

  /// No description provided for @themeSystem.
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get themeSystem;

  /// No description provided for @themeLight.
  ///
  /// In en, this message translates to:
  /// **'Light'**
  String get themeLight;

  /// No description provided for @themeDark.
  ///
  /// In en, this message translates to:
  /// **'Dark'**
  String get themeDark;

  /// No description provided for @languageSection.
  ///
  /// In en, this message translates to:
  /// **'Language'**
  String get languageSection;

  /// No description provided for @languageSystem.
  ///
  /// In en, this message translates to:
  /// **'System Default'**
  String get languageSystem;

  /// No description provided for @languageEnglish.
  ///
  /// In en, this message translates to:
  /// **'English'**
  String get languageEnglish;

  /// No description provided for @languageChinese.
  ///
  /// In en, this message translates to:
  /// **'简体中文'**
  String get languageChinese;

  /// No description provided for @done.
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get done;

  /// No description provided for @updatesSection.
  ///
  /// In en, this message translates to:
  /// **'Updates'**
  String get updatesSection;

  /// No description provided for @currentVersionLabel.
  ///
  /// In en, this message translates to:
  /// **'Current version: {version}'**
  String currentVersionLabel(String version);

  /// No description provided for @checkForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Check for Updates'**
  String get checkForUpdates;

  /// No description provided for @checkForUpdatesCmd.
  ///
  /// In en, this message translates to:
  /// **'Check for Updates…'**
  String get checkForUpdatesCmd;

  /// No description provided for @checkingForUpdates.
  ///
  /// In en, this message translates to:
  /// **'Checking for updates…'**
  String get checkingForUpdates;

  /// No description provided for @upToDate.
  ///
  /// In en, this message translates to:
  /// **'You are up to date'**
  String get upToDate;

  /// No description provided for @updateAvailable.
  ///
  /// In en, this message translates to:
  /// **'Version {version} is available'**
  String updateAvailable(String version);

  /// No description provided for @downloadAndUpdate.
  ///
  /// In en, this message translates to:
  /// **'Download Update'**
  String get downloadAndUpdate;

  /// No description provided for @downloadingUpdate.
  ///
  /// In en, this message translates to:
  /// **'Downloading update… {percent}%'**
  String downloadingUpdate(int percent);

  /// No description provided for @verifyingUpdate.
  ///
  /// In en, this message translates to:
  /// **'Verifying checksum…'**
  String get verifyingUpdate;

  /// No description provided for @restartAndInstall.
  ///
  /// In en, this message translates to:
  /// **'Restart & Install'**
  String get restartAndInstall;

  /// No description provided for @installingUpdate.
  ///
  /// In en, this message translates to:
  /// **'Starting updater…'**
  String get installingUpdate;

  /// No description provided for @openReleasePage.
  ///
  /// In en, this message translates to:
  /// **'Open Release Page'**
  String get openReleasePage;

  /// No description provided for @retryCheck.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retryCheck;

  /// No description provided for @updateFailed.
  ///
  /// In en, this message translates to:
  /// **'Update check failed: {error}'**
  String updateFailed(String error);

  /// No description provided for @clearAction.
  ///
  /// In en, this message translates to:
  /// **'Clear'**
  String get clearAction;

  /// No description provided for @hostOfflineKeysNotice.
  ///
  /// In en, this message translates to:
  /// **'Host is currently offline. Keys will be saved locally to ~/.ruyi/auth.json and take effect when the host connects.'**
  String get hostOfflineKeysNotice;

  /// No description provided for @reasoningLabel.
  ///
  /// In en, this message translates to:
  /// **'Reasoning'**
  String get reasoningLabel;

  /// No description provided for @toolResultLabel.
  ///
  /// In en, this message translates to:
  /// **'Result'**
  String get toolResultLabel;

  /// No description provided for @toolErrorLabel.
  ///
  /// In en, this message translates to:
  /// **'Error'**
  String get toolErrorLabel;

  /// No description provided for @requestFailed.
  ///
  /// In en, this message translates to:
  /// **'Request failed'**
  String get requestFailed;

  /// No description provided for @approvalRequested.
  ///
  /// In en, this message translates to:
  /// **'Approval requested'**
  String get approvalRequested;

  /// No description provided for @presetBuild.
  ///
  /// In en, this message translates to:
  /// **'Preset: build'**
  String get presetBuild;

  /// No description provided for @presetPlan.
  ///
  /// In en, this message translates to:
  /// **'Preset: plan'**
  String get presetPlan;

  /// No description provided for @approvalAsk.
  ///
  /// In en, this message translates to:
  /// **'Approval: ask'**
  String get approvalAsk;

  /// No description provided for @approvalNever.
  ///
  /// In en, this message translates to:
  /// **'Approval: never'**
  String get approvalNever;

  /// No description provided for @policyAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask'**
  String get policyAsk;

  /// No description provided for @policyNever.
  ///
  /// In en, this message translates to:
  /// **'Never'**
  String get policyNever;

  /// No description provided for @policyDigestLabel.
  ///
  /// In en, this message translates to:
  /// **'Digest: {digest}'**
  String policyDigestLabel(String digest);

  /// No description provided for @copySessionId.
  ///
  /// In en, this message translates to:
  /// **'Copy Session ID'**
  String get copySessionId;

  /// No description provided for @sessionIdCopied.
  ///
  /// In en, this message translates to:
  /// **'Session ID copied'**
  String get sessionIdCopied;

  /// No description provided for @noMatchingSessions.
  ///
  /// In en, this message translates to:
  /// **'No matching sessions'**
  String get noMatchingSessions;

  /// No description provided for @justNow.
  ///
  /// In en, this message translates to:
  /// **'now'**
  String get justNow;

  /// No description provided for @minutesAgo.
  ///
  /// In en, this message translates to:
  /// **'{count}m'**
  String minutesAgo(int count);

  /// No description provided for @hoursAgo.
  ///
  /// In en, this message translates to:
  /// **'{count}h'**
  String hoursAgo(int count);

  /// No description provided for @daysAgo.
  ///
  /// In en, this message translates to:
  /// **'{count}d'**
  String daysAgo(int count);

  /// No description provided for @pluginsTitle.
  ///
  /// In en, this message translates to:
  /// **'Plugins'**
  String get pluginsTitle;

  /// No description provided for @skillsTab.
  ///
  /// In en, this message translates to:
  /// **'Skills'**
  String get skillsTab;

  /// No description provided for @mcpTab.
  ///
  /// In en, this message translates to:
  /// **'MCP'**
  String get mcpTab;

  /// No description provided for @newSkill.
  ///
  /// In en, this message translates to:
  /// **'New Skill'**
  String get newSkill;

  /// No description provided for @addMcpServer.
  ///
  /// In en, this message translates to:
  /// **'Add Server'**
  String get addMcpServer;

  /// No description provided for @searchPluginsHint.
  ///
  /// In en, this message translates to:
  /// **'Search skills or MCP servers…'**
  String get searchPluginsHint;

  /// No description provided for @noSkillsFound.
  ///
  /// In en, this message translates to:
  /// **'No local skills found'**
  String get noSkillsFound;

  /// No description provided for @noMcpServersConfigured.
  ///
  /// In en, this message translates to:
  /// **'No MCP servers configured'**
  String get noMcpServersConfigured;

  /// No description provided for @skillNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Skill Name'**
  String get skillNameLabel;

  /// No description provided for @skillDescLabel.
  ///
  /// In en, this message translates to:
  /// **'Description'**
  String get skillDescLabel;

  /// No description provided for @skillScopeWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Workspace'**
  String get skillScopeWorkspace;

  /// No description provided for @skillScopeGlobal.
  ///
  /// In en, this message translates to:
  /// **'Global'**
  String get skillScopeGlobal;

  /// No description provided for @mcpNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Server Name'**
  String get mcpNameLabel;

  /// No description provided for @mcpCommandLabel.
  ///
  /// In en, this message translates to:
  /// **'Command'**
  String get mcpCommandLabel;

  /// No description provided for @mcpArgsLabel.
  ///
  /// In en, this message translates to:
  /// **'Arguments (space-separated)'**
  String get mcpArgsLabel;

  /// No description provided for @mcpUrlLabel.
  ///
  /// In en, this message translates to:
  /// **'Endpoint URL'**
  String get mcpUrlLabel;

  /// No description provided for @mcpTransportStdio.
  ///
  /// In en, this message translates to:
  /// **'stdio'**
  String get mcpTransportStdio;

  /// No description provided for @mcpTransportHttp.
  ///
  /// In en, this message translates to:
  /// **'http'**
  String get mcpTransportHttp;

  /// No description provided for @createAction.
  ///
  /// In en, this message translates to:
  /// **'Create'**
  String get createAction;

  /// No description provided for @saveAction.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get saveAction;

  /// No description provided for @editAction.
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get editAction;

  /// No description provided for @refreshAction.
  ///
  /// In en, this message translates to:
  /// **'Refresh'**
  String get refreshAction;

  /// No description provided for @mcpConfigHint.
  ///
  /// In en, this message translates to:
  /// **'Saved to ~/.ruyi/mcp.json'**
  String get mcpConfigHint;

  /// No description provided for @providersSection.
  ///
  /// In en, this message translates to:
  /// **'Model Providers'**
  String get providersSection;

  /// No description provided for @providersDialogSubtitle.
  ///
  /// In en, this message translates to:
  /// **'Supports DeepSeek Official, Magpie local gateway, and OpenAI-compatible custom gateways. Keys are stored in ~/.ruyi/auth.json.'**
  String get providersDialogSubtitle;

  /// No description provided for @providerDeepSeekTitle.
  ///
  /// In en, this message translates to:
  /// **'DeepSeek Official'**
  String get providerDeepSeekTitle;

  /// No description provided for @providerDeepSeekDesc.
  ///
  /// In en, this message translates to:
  /// **'Direct API with built-in deepseek-flash, deepseek-chat, and deepseek-v4-pro'**
  String get providerDeepSeekDesc;

  /// No description provided for @providerMagpieTitle.
  ///
  /// In en, this message translates to:
  /// **'Magpie Local Gateway'**
  String get providerMagpieTitle;

  /// No description provided for @providerMagpieDesc.
  ///
  /// In en, this message translates to:
  /// **'OpenAI-compatible local gateway with auto-discovery via /v1/models'**
  String get providerMagpieDesc;

  /// No description provided for @apiKeyLabel.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get apiKeyLabel;

  /// No description provided for @magpieKeyOptionalLabel.
  ///
  /// In en, this message translates to:
  /// **'Gateway Key (optional)'**
  String get magpieKeyOptionalLabel;

  /// No description provided for @magpieKeyOptionalHint.
  ///
  /// In en, this message translates to:
  /// **'Not required locally unless gateway authentication is enabled'**
  String get magpieKeyOptionalHint;

  /// No description provided for @providerStatusConfigured.
  ///
  /// In en, this message translates to:
  /// **'Configured'**
  String get providerStatusConfigured;

  /// No description provided for @providerStatusUnconfigured.
  ///
  /// In en, this message translates to:
  /// **'Not configured'**
  String get providerStatusUnconfigured;

  /// No description provided for @providerStatusLocalOptional.
  ///
  /// In en, this message translates to:
  /// **'Local (optional key)'**
  String get providerStatusLocalOptional;

  /// No description provided for @providerStatusEnv.
  ///
  /// In en, this message translates to:
  /// **'Env var'**
  String get providerStatusEnv;

  /// No description provided for @providerStatusAuthFile.
  ///
  /// In en, this message translates to:
  /// **'Saved key'**
  String get providerStatusAuthFile;

  /// No description provided for @providerModelsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 model} other{{count} models}}'**
  String providerModelsCount(int count);

  /// No description provided for @syncModels.
  ///
  /// In en, this message translates to:
  /// **'Sync Models'**
  String get syncModels;

  /// No description provided for @syncingModels.
  ///
  /// In en, this message translates to:
  /// **'Syncing…'**
  String get syncingModels;

  /// No description provided for @syncModelsDone.
  ///
  /// In en, this message translates to:
  /// **'Synced {count} models'**
  String syncModelsDone(int count);

  /// No description provided for @syncModelsEmpty.
  ///
  /// In en, this message translates to:
  /// **'No models found — make sure Magpie is running'**
  String get syncModelsEmpty;

  /// No description provided for @retry.
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// No description provided for @rename.
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get rename;

  /// No description provided for @copied.
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get copied;

  /// No description provided for @openInEditor.
  ///
  /// In en, this message translates to:
  /// **'Open in editor'**
  String get openInEditor;

  /// No description provided for @close.
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// No description provided for @save.
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// No description provided for @delete.
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// No description provided for @testConnection.
  ///
  /// In en, this message translates to:
  /// **'Test connection'**
  String get testConnection;

  /// No description provided for @modeReal.
  ///
  /// In en, this message translates to:
  /// **'Real'**
  String get modeReal;

  /// No description provided for @modeDryRun.
  ///
  /// In en, this message translates to:
  /// **'Dry-run'**
  String get modeDryRun;

  /// No description provided for @modeReplay.
  ///
  /// In en, this message translates to:
  /// **'Replay'**
  String get modeReplay;

  /// No description provided for @forkAtMessage.
  ///
  /// In en, this message translates to:
  /// **'Fork from here'**
  String get forkAtMessage;

  /// No description provided for @rollbackToHere.
  ///
  /// In en, this message translates to:
  /// **'Rollback to here'**
  String get rollbackToHere;

  /// No description provided for @kernelMissingTitle.
  ///
  /// In en, this message translates to:
  /// **'Kernel not connected'**
  String get kernelMissingTitle;

  /// No description provided for @kernelMissingBody.
  ///
  /// In en, this message translates to:
  /// **'Kernel binary is unavailable. Prompts cannot run until the host and kernel are ready.'**
  String get kernelMissingBody;

  /// No description provided for @dataManagement.
  ///
  /// In en, this message translates to:
  /// **'Data management'**
  String get dataManagement;

  /// No description provided for @clearUnusedBlobs.
  ///
  /// In en, this message translates to:
  /// **'Clean unused blobs'**
  String get clearUnusedBlobs;

  /// No description provided for @updateChannel.
  ///
  /// In en, this message translates to:
  /// **'Update channel'**
  String get updateChannel;

  /// No description provided for @confirmDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Confirm delete'**
  String get confirmDeleteTitle;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) =>
      <String>['en', 'zh'].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'en':
      return AppLocalizationsEn();
    case 'zh':
      return AppLocalizationsZh();
  }

  throw FlutterError(
    'AppLocalizations.delegate failed to load unsupported locale "$locale". This is likely '
    'an issue with the localizations generation tool. Please file an issue '
    'on GitHub with a reproducible sample app and the gen-l10n configuration '
    'that was used.',
  );
}
