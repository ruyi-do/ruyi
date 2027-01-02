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
  /// **'Ruyi'**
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
  /// **'New session'**
  String get newRealSession;

  /// No description provided for @newDryRunSession.
  ///
  /// In en, this message translates to:
  /// **'New dry-run session'**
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
  /// **'Settings…'**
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
  /// **'Filter sessions'**
  String get search;

  /// No description provided for @hideSearch.
  ///
  /// In en, this message translates to:
  /// **'Hide filter'**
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
  /// **'Ask Ruyi… (⌘Enter to send)'**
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
  /// **'Total {totalTokens} · Cache {cachePct}%'**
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
  /// **'Cancel Revert'**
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
  /// **'Settings'**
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
  /// **'Clean unused cache'**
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

  /// No description provided for @uiFeedbackConfirm.
  ///
  /// In en, this message translates to:
  /// **'Confirm'**
  String get uiFeedbackConfirm;

  /// No description provided for @providerAuthDlgHostClientIsNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'Host client is not configured'**
  String get providerAuthDlgHostClientIsNotConfigured;

  /// No description provided for @providerAuthDlgOfficialAnthropicMessagesApiClaud.
  ///
  /// In en, this message translates to:
  /// **'Official Anthropic Messages API (Claude models).'**
  String get providerAuthDlgOfficialAnthropicMessagesApiClaud;

  /// No description provided for @connectHostDlgEnterAValidHttpOr.
  ///
  /// In en, this message translates to:
  /// **'Enter a valid http:// or https:// URL'**
  String get connectHostDlgEnterAValidHttpOr;

  /// No description provided for @connectHostDlgAttachToAnAlreadyRunning.
  ///
  /// In en, this message translates to:
  /// **'Attach to an already running remote or local ruyi-host daemon.'**
  String get connectHostDlgAttachToAnAlreadyRunning;

  /// No description provided for @connectHostDlgShowToken.
  ///
  /// In en, this message translates to:
  /// **'Show token'**
  String get connectHostDlgShowToken;

  /// No description provided for @connectHostDlgHideToken.
  ///
  /// In en, this message translates to:
  /// **'Hide token'**
  String get connectHostDlgHideToken;

  /// No description provided for @connectHostDlgCopyLogs.
  ///
  /// In en, this message translates to:
  /// **'Copy logs'**
  String get connectHostDlgCopyLogs;

  /// No description provided for @pluginsViewMcpRuntimeReloaded.
  ///
  /// In en, this message translates to:
  /// **'MCP runtime reloaded'**
  String get pluginsViewMcpRuntimeReloaded;

  /// No description provided for @pluginsViewReloadFailed.
  ///
  /// In en, this message translates to:
  /// **'Reload failed'**
  String get pluginsViewReloadFailed;

  /// No description provided for @pluginsViewMcpReloadFailed.
  ///
  /// In en, this message translates to:
  /// **'MCP reload failed'**
  String get pluginsViewMcpReloadFailed;

  /// No description provided for @pluginsViewConnectionFailed.
  ///
  /// In en, this message translates to:
  /// **'Connection failed'**
  String get pluginsViewConnectionFailed;

  /// No description provided for @pluginsViewHostApiIsNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Host API is not connected'**
  String get pluginsViewHostApiIsNotConnected;

  /// No description provided for @pluginsViewDeleteSkill.
  ///
  /// In en, this message translates to:
  /// **'Delete skill?'**
  String get pluginsViewDeleteSkill;

  /// No description provided for @pluginsViewThisRemovesRuyiSkillsOnly.
  ///
  /// In en, this message translates to:
  /// **'This removes ~/.ruyi/skills/{sName}. Only user skills under ~/.ruyi can be deleted here.'**
  String pluginsViewThisRemovesRuyiSkillsOnly(String sName);

  /// No description provided for @pluginsViewDeleteMcpServer.
  ///
  /// In en, this message translates to:
  /// **'Delete MCP server?'**
  String get pluginsViewDeleteMcpServer;

  /// No description provided for @pluginsViewRemoveFromRuyiMcpJson.
  ///
  /// In en, this message translates to:
  /// **'Remove \"{entryName}\" from ~/.ruyi/mcp.json? Running sessions will lose its tools after reload.'**
  String pluginsViewRemoveFromRuyiMcpJson(String entryName);

  /// No description provided for @pluginsViewFilterSkills.
  ///
  /// In en, this message translates to:
  /// **'Filter skills…'**
  String get pluginsViewFilterSkills;

  /// No description provided for @pluginsViewFilterMcpServers.
  ///
  /// In en, this message translates to:
  /// **'Filter MCP servers…'**
  String get pluginsViewFilterMcpServers;

  /// No description provided for @pluginsViewBackToWorkbench.
  ///
  /// In en, this message translates to:
  /// **'Back to workbench'**
  String get pluginsViewBackToWorkbench;

  /// No description provided for @pluginsViewClearSearch.
  ///
  /// In en, this message translates to:
  /// **'Clear search'**
  String get pluginsViewClearSearch;

  /// No description provided for @pluginsViewReloadMcpRuntime.
  ///
  /// In en, this message translates to:
  /// **'Reload MCP runtime'**
  String get pluginsViewReloadMcpRuntime;

  /// No description provided for @pluginsViewExtensionsHookSkillRuntimeEnabled.
  ///
  /// In en, this message translates to:
  /// **'Extensions: hook / skill runtime enabled; tool / agent are validation previews only. Subagents: agent manifests run through subagent.parallel; the built-in kernel subagent tool still uses its fixed template.'**
  String get pluginsViewExtensionsHookSkillRuntimeEnabled;

  /// No description provided for @pluginsViewAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get pluginsViewAll;

  /// No description provided for @pluginsViewSelectASkillToInspect.
  ///
  /// In en, this message translates to:
  /// **'Select a skill to inspect its instructions'**
  String get pluginsViewSelectASkillToInspect;

  /// No description provided for @pluginsViewEditSkill.
  ///
  /// In en, this message translates to:
  /// **'Edit skill'**
  String get pluginsViewEditSkill;

  /// No description provided for @pluginsViewPathCopied.
  ///
  /// In en, this message translates to:
  /// **'Path copied'**
  String get pluginsViewPathCopied;

  /// No description provided for @pluginsViewPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get pluginsViewPreview;

  /// No description provided for @pluginsViewSource.
  ///
  /// In en, this message translates to:
  /// **'Source'**
  String get pluginsViewSource;

  /// No description provided for @pluginsViewMcpRuntimeIsNotAttached.
  ///
  /// In en, this message translates to:
  /// **'MCP runtime is not attached. Changes are saved to ~/.ruyi/mcp.json and take effect after the host starts its MCP runtime.'**
  String get pluginsViewMcpRuntimeIsNotAttached;

  /// No description provided for @pluginsViewConnectedTools.
  ///
  /// In en, this message translates to:
  /// **'Connected · {count} tools'**
  String pluginsViewConnectedTools(String count);

  /// No description provided for @pluginsViewConnecting.
  ///
  /// In en, this message translates to:
  /// **'connecting'**
  String get pluginsViewConnecting;

  /// No description provided for @pluginsViewError.
  ///
  /// In en, this message translates to:
  /// **'error'**
  String get pluginsViewError;

  /// No description provided for @pluginsViewDisabled.
  ///
  /// In en, this message translates to:
  /// **'disabled'**
  String get pluginsViewDisabled;

  /// No description provided for @pluginsViewNotAttached.
  ///
  /// In en, this message translates to:
  /// **'not attached'**
  String get pluginsViewNotAttached;

  /// No description provided for @pluginsViewInstructionsMarkdown.
  ///
  /// In en, this message translates to:
  /// **'Instructions (Markdown)'**
  String get pluginsViewInstructionsMarkdown;

  /// No description provided for @customProviderDlgProviderIdMustStartWith.
  ///
  /// In en, this message translates to:
  /// **'Provider ID must start with a lowercase letter/digit (a-z, 0-9, -, _).'**
  String get customProviderDlgProviderIdMustStartWith;

  /// No description provided for @customProviderDlgBaseUrlMustBeA.
  ///
  /// In en, this message translates to:
  /// **'Base URL must be a valid http:// or https:// URL.'**
  String get customProviderDlgBaseUrlMustBeA;

  /// No description provided for @customProviderDlgHostDaemonIsNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Host daemon is not connected.'**
  String get customProviderDlgHostDaemonIsNotConnected;

  /// No description provided for @customProviderDlgEditProvider.
  ///
  /// In en, this message translates to:
  /// **'Edit Provider'**
  String get customProviderDlgEditProvider;

  /// No description provided for @customProviderDlgAddCustomProvider.
  ///
  /// In en, this message translates to:
  /// **'Add Custom Provider'**
  String get customProviderDlgAddCustomProvider;

  /// No description provided for @customProviderDlgProviderId.
  ///
  /// In en, this message translates to:
  /// **'Provider ID'**
  String get customProviderDlgProviderId;

  /// No description provided for @customProviderDlgDisplayName.
  ///
  /// In en, this message translates to:
  /// **'Display Name'**
  String get customProviderDlgDisplayName;

  /// No description provided for @customProviderDlgBaseUrl.
  ///
  /// In en, this message translates to:
  /// **'Base URL'**
  String get customProviderDlgBaseUrl;

  /// No description provided for @customProviderDlgProtocol.
  ///
  /// In en, this message translates to:
  /// **'Protocol'**
  String get customProviderDlgProtocol;

  /// No description provided for @customProviderDlgThinkingFormat.
  ///
  /// In en, this message translates to:
  /// **'Thinking Format'**
  String get customProviderDlgThinkingFormat;

  /// No description provided for @customProviderDlgNone.
  ///
  /// In en, this message translates to:
  /// **'None'**
  String get customProviderDlgNone;

  /// No description provided for @customProviderDlgDeepseekObject.
  ///
  /// In en, this message translates to:
  /// **'DeepSeek object'**
  String get customProviderDlgDeepseekObject;

  /// No description provided for @customProviderDlgApiKey.
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get customProviderDlgApiKey;

  /// No description provided for @customProviderDlgLeaveBlankToKeepExisting.
  ///
  /// In en, this message translates to:
  /// **'Leave blank to keep existing key'**
  String get customProviderDlgLeaveBlankToKeepExisting;

  /// No description provided for @customProviderDlgAuthOptionalLocalEndpoint.
  ///
  /// In en, this message translates to:
  /// **'Auth optional (local endpoint)'**
  String get customProviderDlgAuthOptionalLocalEndpoint;

  /// No description provided for @customProviderDlgModelsIdOrIdName.
  ///
  /// In en, this message translates to:
  /// **'Models (id or id:name, comma or newline separated)'**
  String get customProviderDlgModelsIdOrIdName;

  /// No description provided for @customProviderDlgTesting.
  ///
  /// In en, this message translates to:
  /// **'Testing...'**
  String get customProviderDlgTesting;

  /// No description provided for @customProviderDlgTest.
  ///
  /// In en, this message translates to:
  /// **'Test'**
  String get customProviderDlgTest;

  /// No description provided for @customProviderDlgSaving.
  ///
  /// In en, this message translates to:
  /// **'Saving...'**
  String get customProviderDlgSaving;

  /// No description provided for @extExtensionSaved.
  ///
  /// In en, this message translates to:
  /// **'Extension saved'**
  String get extExtensionSaved;

  /// No description provided for @extDeleteExtension.
  ///
  /// In en, this message translates to:
  /// **'Delete extension?'**
  String get extDeleteExtension;

  /// No description provided for @extThisRemovesRuyiExtensionsJson.
  ///
  /// In en, this message translates to:
  /// **'This removes ~/.ruyi/extensions/{entryId}.json immediately.'**
  String extThisRemovesRuyiExtensionsJson(String entryId);

  /// No description provided for @extConnectToTheHostTo.
  ///
  /// In en, this message translates to:
  /// **'Connect to the host to manage user extension manifests in ~/.ruyi/extensions.'**
  String get extConnectToTheHostTo;

  /// No description provided for @extCouldNotLoadExtensions.
  ///
  /// In en, this message translates to:
  /// **'Could not load extensions'**
  String get extCouldNotLoadExtensions;

  /// No description provided for @extManageUserManifestsForHooks.
  ///
  /// In en, this message translates to:
  /// **'Manage user manifests for hooks, skills, tools and agents. Workspace .ruyi/extensions entries remain read-only here.'**
  String get extManageUserManifestsForHooks;

  /// No description provided for @extReload.
  ///
  /// In en, this message translates to:
  /// **'Reload'**
  String get extReload;

  /// No description provided for @extAddExtension.
  ///
  /// In en, this message translates to:
  /// **'Add extension'**
  String get extAddExtension;

  /// No description provided for @extEnableAll.
  ///
  /// In en, this message translates to:
  /// **'Enable all'**
  String get extEnableAll;

  /// No description provided for @extDisableAll.
  ///
  /// In en, this message translates to:
  /// **'Disable all'**
  String get extDisableAll;

  /// No description provided for @extNoExtensionManifests.
  ///
  /// In en, this message translates to:
  /// **'No extension manifests'**
  String get extNoExtensionManifests;

  /// No description provided for @extHookAndSkillManifestsTake.
  ///
  /// In en, this message translates to:
  /// **'Hook and skill manifests take effect immediately after saving; tool and agent manifests are validated previews.'**
  String get extHookAndSkillManifestsTake;

  /// No description provided for @extNoExtensions.
  ///
  /// In en, this message translates to:
  /// **'No {kindFilter} extensions'**
  String extNoExtensions(String kindFilter);

  /// No description provided for @extSubagentManifests.
  ///
  /// In en, this message translates to:
  /// **'Subagent manifests'**
  String get extSubagentManifests;

  /// No description provided for @extReadOnlyListOfRuyi.
  ///
  /// In en, this message translates to:
  /// **'Read-only list of ~/.ruyi/subagents and workspace .ruyi/subagents manifests resolved by subagent.parallel. The built-in kernel subagent tool uses a fixed template.'**
  String get extReadOnlyListOfRuyi;

  /// No description provided for @extCouldNotLoadSubagentManifests.
  ///
  /// In en, this message translates to:
  /// **'Could not load subagent manifests'**
  String get extCouldNotLoadSubagentManifests;

  /// No description provided for @extNoSubagentManifestsAddJson.
  ///
  /// In en, this message translates to:
  /// **'No subagent manifests. Add JSON files under ~/.ruyi/subagents or <workspace>/.ruyi/subagents.'**
  String get extNoSubagentManifestsAddJson;

  /// No description provided for @extEditExtension.
  ///
  /// In en, this message translates to:
  /// **'Edit extension'**
  String get extEditExtension;

  /// No description provided for @extDeleteExtension2.
  ///
  /// In en, this message translates to:
  /// **'Delete extension'**
  String get extDeleteExtension2;

  /// No description provided for @extModeDefaultTools.
  ///
  /// In en, this message translates to:
  /// **'Mode-default tools'**
  String get extModeDefaultTools;

  /// No description provided for @extDefaultModel.
  ///
  /// In en, this message translates to:
  /// **'default model'**
  String get extDefaultModel;

  /// No description provided for @extSteps.
  ///
  /// In en, this message translates to:
  /// **'≤ {maxSteps} steps'**
  String extSteps(String maxSteps);

  /// No description provided for @extDefaultStepLimit.
  ///
  /// In en, this message translates to:
  /// **'default step limit'**
  String get extDefaultStepLimit;

  /// No description provided for @extReadOnly.
  ///
  /// In en, this message translates to:
  /// **'read-only'**
  String get extReadOnly;

  /// No description provided for @extReadWrite.
  ///
  /// In en, this message translates to:
  /// **'read/write'**
  String get extReadWrite;

  /// No description provided for @extIdMustMatchAZa.
  ///
  /// In en, this message translates to:
  /// **'ID must match ^[a-zA-Z0-9][a-zA-Z0-9._-]\'{\'0,63\'}\'\$'**
  String get extIdMustMatchAZa;

  /// No description provided for @extNameMustNotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Name must not be empty'**
  String get extNameMustNotBeEmpty;

  /// No description provided for @extHookCommandMustNotBe.
  ///
  /// In en, this message translates to:
  /// **'Hook command must not be empty'**
  String get extHookCommandMustNotBe;

  /// No description provided for @extSkillPathMustNotBe.
  ///
  /// In en, this message translates to:
  /// **'Skill path must not be empty'**
  String get extSkillPathMustNotBe;

  /// No description provided for @extId.
  ///
  /// In en, this message translates to:
  /// **'ID'**
  String get extId;

  /// No description provided for @extVersion.
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get extVersion;

  /// No description provided for @extName.
  ///
  /// In en, this message translates to:
  /// **'Name'**
  String get extName;

  /// No description provided for @extKind.
  ///
  /// In en, this message translates to:
  /// **'Kind'**
  String get extKind;

  /// No description provided for @extEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled'**
  String get extEnabled;

  /// No description provided for @extSkillDirectoryRelativeToManifest.
  ///
  /// In en, this message translates to:
  /// **'Skill directory (relative to manifest)'**
  String get extSkillDirectoryRelativeToManifest;

  /// No description provided for @extTheDirectoryMustStayInside.
  ///
  /// In en, this message translates to:
  /// **'The directory must stay inside ~/.ruyi/extensions and contain SKILL.md.'**
  String get extTheDirectoryMustStayInside;

  /// No description provided for @extEvent.
  ///
  /// In en, this message translates to:
  /// **'Event'**
  String get extEvent;

  /// No description provided for @extPretoolBeforeTool.
  ///
  /// In en, this message translates to:
  /// **'preTool · before tool'**
  String get extPretoolBeforeTool;

  /// No description provided for @extPosttoolAfterTool.
  ///
  /// In en, this message translates to:
  /// **'postTool · after tool'**
  String get extPosttoolAfterTool;

  /// No description provided for @extUserpromptsubmitBeforePrompt.
  ///
  /// In en, this message translates to:
  /// **'userPromptSubmit · before prompt'**
  String get extUserpromptsubmitBeforePrompt;

  /// No description provided for @extStopAfterTurn.
  ///
  /// In en, this message translates to:
  /// **'stop · after turn'**
  String get extStopAfterTurn;

  /// No description provided for @extPrellmBeforeModelCall.
  ///
  /// In en, this message translates to:
  /// **'preLLM · before model call'**
  String get extPrellmBeforeModelCall;

  /// No description provided for @extPostllmAfterModelCall.
  ///
  /// In en, this message translates to:
  /// **'postLLM · after model call'**
  String get extPostllmAfterModelCall;

  /// No description provided for @extToolsAllSupportedToolsNone.
  ///
  /// In en, this message translates to:
  /// **'Tools · all supported tools (none selected)'**
  String get extToolsAllSupportedToolsNone;

  /// No description provided for @extCommand.
  ///
  /// In en, this message translates to:
  /// **'Command'**
  String get extCommand;

  /// No description provided for @extCapabilities.
  ///
  /// In en, this message translates to:
  /// **'Capabilities'**
  String get extCapabilities;

  /// No description provided for @extLimitsOptional.
  ///
  /// In en, this message translates to:
  /// **'Limits (optional)'**
  String get extLimitsOptional;

  /// No description provided for @hooksHookSaved.
  ///
  /// In en, this message translates to:
  /// **'Hook saved'**
  String get hooksHookSaved;

  /// No description provided for @hooksExtensionHookUpdated.
  ///
  /// In en, this message translates to:
  /// **'Extension Hook updated'**
  String get hooksExtensionHookUpdated;

  /// No description provided for @hooksDeleteHook.
  ///
  /// In en, this message translates to:
  /// **'Delete Hook?'**
  String get hooksDeleteHook;

  /// No description provided for @hooksThisRemovesTheHookFrom.
  ///
  /// In en, this message translates to:
  /// **'This removes the Hook from ~/.ruyi/hooks.json immediately.'**
  String get hooksThisRemovesTheHookFrom;

  /// No description provided for @hooksRuntimeStatisticsWillAppearHere.
  ///
  /// In en, this message translates to:
  /// **'Runtime statistics will appear here after the first Hook run (current host process only).'**
  String get hooksRuntimeStatisticsWillAppearHere;

  /// No description provided for @hooksConnectToTheHostTo.
  ///
  /// In en, this message translates to:
  /// **'Connect to the host to manage lifecycle hooks stored in ~/.ruyi/hooks.json.'**
  String get hooksConnectToTheHostTo;

  /// No description provided for @hooksCouldNotLoadHooksJson.
  ///
  /// In en, this message translates to:
  /// **'Could not load hooks.json'**
  String get hooksCouldNotLoadHooksJson;

  /// No description provided for @hooksNoHooksConfigured.
  ///
  /// In en, this message translates to:
  /// **'No hooks configured'**
  String get hooksNoHooksConfigured;

  /// No description provided for @hooksCreateAHookToIntercept.
  ///
  /// In en, this message translates to:
  /// **'Create a Hook to intercept prompts, enrich tool results, or stop a turn early.'**
  String get hooksCreateAHookToIntercept;

  /// No description provided for @hooksNewHook.
  ///
  /// In en, this message translates to:
  /// **'New Hook'**
  String get hooksNewHook;

  /// No description provided for @hooksBrowseExtensions.
  ///
  /// In en, this message translates to:
  /// **'Browse extensions'**
  String get hooksBrowseExtensions;

  /// No description provided for @hooksShellCommandsRunBeforeOr.
  ///
  /// In en, this message translates to:
  /// **'Shell commands run before or after tool calls. Higher priority runs first; empty tool selection applies to all tools.'**
  String get hooksShellCommandsRunBeforeOr;

  /// No description provided for @hooksExtensionHooks.
  ///
  /// In en, this message translates to:
  /// **'Extension Hooks'**
  String get hooksExtensionHooks;

  /// No description provided for @hooksHookKindManifestsFromRuyi.
  ///
  /// In en, this message translates to:
  /// **'Hook-kind manifests from ~/.ruyi/extensions (toggle here) and workspace .ruyi/extensions (read-only). Edit manifest contents in Extensions.'**
  String get hooksHookKindManifestsFromRuyi;

  /// No description provided for @hooksRunsOkNonZeroErrors.
  ///
  /// In en, this message translates to:
  /// **'{total} runs · {ok} ok · {nonZero} non-zero · {errors} errors'**
  String hooksRunsOkNonZeroErrors(
    String total,
    String ok,
    String nonZero,
    String errors,
  );

  /// No description provided for @hooksRuntimeStatistics.
  ///
  /// In en, this message translates to:
  /// **'Runtime statistics'**
  String get hooksRuntimeStatistics;

  /// No description provided for @hooksInMemoryCountersSinceHost.
  ///
  /// In en, this message translates to:
  /// **'In-memory counters since host start; reset on restart.'**
  String get hooksInMemoryCountersSinceHost;

  /// No description provided for @hooksIssues.
  ///
  /// In en, this message translates to:
  /// **'{event} ×{total} · {issues} issues'**
  String hooksIssues(String event, String total, String issues);

  /// No description provided for @hooksAllTools.
  ///
  /// In en, this message translates to:
  /// **'All tools'**
  String get hooksAllTools;

  /// No description provided for @hooksEditHook.
  ///
  /// In en, this message translates to:
  /// **'Edit Hook'**
  String get hooksEditHook;

  /// No description provided for @hooksDeleteHook2.
  ///
  /// In en, this message translates to:
  /// **'Delete Hook'**
  String get hooksDeleteHook2;

  /// No description provided for @hooksReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Read-only'**
  String get hooksReadOnly;

  /// No description provided for @hooksEnabled.
  ///
  /// In en, this message translates to:
  /// **'Enabled'**
  String get hooksEnabled;

  /// No description provided for @hooksDisabled.
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get hooksDisabled;

  /// No description provided for @hooksPriority.
  ///
  /// In en, this message translates to:
  /// **'Priority'**
  String get hooksPriority;

  /// No description provided for @hooksToolsAllToolsNoneSelected.
  ///
  /// In en, this message translates to:
  /// **'Tools · all tools (none selected)'**
  String get hooksToolsAllToolsNoneSelected;

  /// No description provided for @hooksCommandMustNotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Command must not be empty'**
  String get hooksCommandMustNotBeEmpty;

  /// No description provided for @schedulesScheduleSaved.
  ///
  /// In en, this message translates to:
  /// **'Schedule saved'**
  String get schedulesScheduleSaved;

  /// No description provided for @schedulesScheduleStarted.
  ///
  /// In en, this message translates to:
  /// **'Schedule started'**
  String get schedulesScheduleStarted;

  /// No description provided for @schedulesStartedSession.
  ///
  /// In en, this message translates to:
  /// **'Started session {sessionId}'**
  String schedulesStartedSession(String sessionId);

  /// No description provided for @schedulesDeleteSchedule.
  ///
  /// In en, this message translates to:
  /// **'Delete schedule?'**
  String get schedulesDeleteSchedule;

  /// No description provided for @schedulesThisRemovesTheScheduleImmediately.
  ///
  /// In en, this message translates to:
  /// **'This removes the schedule immediately. Sessions it created are kept.'**
  String get schedulesThisRemovesTheScheduleImmediately;

  /// No description provided for @schedulesConnectToTheHostTo.
  ///
  /// In en, this message translates to:
  /// **'Connect to the host to manage scheduled tasks stored in ~/.ruyi/schedules.json.'**
  String get schedulesConnectToTheHostTo;

  /// No description provided for @schedulesCouldNotLoadSchedules.
  ///
  /// In en, this message translates to:
  /// **'Could not load schedules'**
  String get schedulesCouldNotLoadSchedules;

  /// No description provided for @schedulesCronSchedulesCreateANew.
  ///
  /// In en, this message translates to:
  /// **'Cron schedules create a new session and enqueue the prompt while ruyi-host is running.'**
  String get schedulesCronSchedulesCreateANew;

  /// No description provided for @schedulesAddSchedule.
  ///
  /// In en, this message translates to:
  /// **'Add schedule'**
  String get schedulesAddSchedule;

  /// No description provided for @schedulesNoScheduledTasks.
  ///
  /// In en, this message translates to:
  /// **'No scheduled tasks'**
  String get schedulesNoScheduledTasks;

  /// No description provided for @schedulesAddACronScheduleTo.
  ///
  /// In en, this message translates to:
  /// **'Add a cron schedule to start recurring work automatically.'**
  String get schedulesAddACronScheduleTo;

  /// No description provided for @schedulesUntitledSchedule.
  ///
  /// In en, this message translates to:
  /// **'Untitled schedule'**
  String get schedulesUntitledSchedule;

  /// No description provided for @schedulesDefaultWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Default workspace'**
  String get schedulesDefaultWorkspace;

  /// No description provided for @schedulesNext.
  ///
  /// In en, this message translates to:
  /// **'Next {next}'**
  String schedulesNext(String next);

  /// No description provided for @schedulesPaused.
  ///
  /// In en, this message translates to:
  /// **'Paused'**
  String get schedulesPaused;

  /// No description provided for @schedulesLast.
  ///
  /// In en, this message translates to:
  /// **'Last {last}'**
  String schedulesLast(String last);

  /// No description provided for @schedulesZone.
  ///
  /// In en, this message translates to:
  /// **'Zone {trim}'**
  String schedulesZone(String trim);

  /// No description provided for @schedulesRunNow.
  ///
  /// In en, this message translates to:
  /// **'Run now'**
  String get schedulesRunNow;

  /// No description provided for @schedulesEditSchedule.
  ///
  /// In en, this message translates to:
  /// **'Edit schedule'**
  String get schedulesEditSchedule;

  /// No description provided for @schedulesDeleteSchedule2.
  ///
  /// In en, this message translates to:
  /// **'Delete schedule'**
  String get schedulesDeleteSchedule2;

  /// No description provided for @schedulesCronMustNotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Cron must not be empty'**
  String get schedulesCronMustNotBeEmpty;

  /// No description provided for @schedulesPromptMustNotBeEmpty.
  ///
  /// In en, this message translates to:
  /// **'Prompt must not be empty'**
  String get schedulesPromptMustNotBeEmpty;

  /// No description provided for @schedulesWorkspaceRootMustBeAn.
  ///
  /// In en, this message translates to:
  /// **'Workspace root must be an absolute path'**
  String get schedulesWorkspaceRootMustBeAn;

  /// No description provided for @schedulesNameOptional.
  ///
  /// In en, this message translates to:
  /// **'Name (optional)'**
  String get schedulesNameOptional;

  /// No description provided for @schedulesWeekdayStandupSummary.
  ///
  /// In en, this message translates to:
  /// **'Weekday standup summary'**
  String get schedulesWeekdayStandupSummary;

  /// No description provided for @schedulesCronMinuteHourDayMonth.
  ///
  /// In en, this message translates to:
  /// **'Cron (minute hour day month weekday)'**
  String get schedulesCronMinuteHourDayMonth;

  /// No description provided for @schedulesTimezoneOptionalIanaName.
  ///
  /// In en, this message translates to:
  /// **'Timezone (optional IANA name)'**
  String get schedulesTimezoneOptionalIanaName;

  /// No description provided for @schedulesCronIsEvaluatedInThis.
  ///
  /// In en, this message translates to:
  /// **'Cron is evaluated in this timezone. Leave empty to use the host local timezone.'**
  String get schedulesCronIsEvaluatedInThis;

  /// No description provided for @schedulesWorkspaceRootOptionalAbsolutePath.
  ///
  /// In en, this message translates to:
  /// **'Workspace root (optional absolute path)'**
  String get schedulesWorkspaceRootOptionalAbsolutePath;

  /// No description provided for @schedulesLeaveEmptyToUseThe.
  ///
  /// In en, this message translates to:
  /// **'Leave empty to use the host default workspace.'**
  String get schedulesLeaveEmptyToUseThe;

  /// No description provided for @schedulesPrompt.
  ///
  /// In en, this message translates to:
  /// **'Prompt'**
  String get schedulesPrompt;

  /// No description provided for @settingsdlgGeneral.
  ///
  /// In en, this message translates to:
  /// **'General'**
  String get settingsdlgGeneral;

  /// No description provided for @settingsdlgAppearance.
  ///
  /// In en, this message translates to:
  /// **'Appearance'**
  String get settingsdlgAppearance;

  /// No description provided for @settingsdlgExtensions.
  ///
  /// In en, this message translates to:
  /// **'Extensions'**
  String get settingsdlgExtensions;

  /// No description provided for @settingsdlgHook.
  ///
  /// In en, this message translates to:
  /// **'Hook'**
  String get settingsdlgHook;

  /// No description provided for @settingsdlgSchedules.
  ///
  /// In en, this message translates to:
  /// **'Schedules'**
  String get settingsdlgSchedules;

  /// No description provided for @settingsdlgChangesAreSavedAutomatically.
  ///
  /// In en, this message translates to:
  /// **'Changes are saved automatically'**
  String get settingsdlgChangesAreSavedAutomatically;

  /// No description provided for @settingsdlgStable.
  ///
  /// In en, this message translates to:
  /// **'Stable'**
  String get settingsdlgStable;

  /// No description provided for @settingsdlgPreview.
  ///
  /// In en, this message translates to:
  /// **'Preview'**
  String get settingsdlgPreview;

  /// No description provided for @settingsdlgHostIsNotConfigured.
  ///
  /// In en, this message translates to:
  /// **'Host is not configured'**
  String get settingsdlgHostIsNotConfigured;

  /// No description provided for @settingsdlgUnusedCacheFilesUnderRuyi.
  ///
  /// In en, this message translates to:
  /// **'Unused cache files under ~/.ruyi/blobs will be deleted. Session events are not modified.'**
  String get settingsdlgUnusedCacheFilesUnderRuyi;

  /// No description provided for @settingsdlgDeletedUnusedCacheFiles.
  ///
  /// In en, this message translates to:
  /// **'Deleted {count} unused cache files'**
  String settingsdlgDeletedUnusedCacheFiles(String count);

  /// No description provided for @settingsdlgDiagnosticsCopiedNoSecretsIncluded.
  ///
  /// In en, this message translates to:
  /// **'Diagnostics copied (no secrets included)'**
  String get settingsdlgDiagnosticsCopiedNoSecretsIncluded;

  /// No description provided for @settingsdlgRunHealthCheck.
  ///
  /// In en, this message translates to:
  /// **'Run health check'**
  String get settingsdlgRunHealthCheck;

  /// No description provided for @settingsdlgCopyDiagnostics.
  ///
  /// In en, this message translates to:
  /// **'Copy diagnostics'**
  String get settingsdlgCopyDiagnostics;

  /// No description provided for @settingsdlgNoFailuresRecorded.
  ///
  /// In en, this message translates to:
  /// **'no failures recorded'**
  String get settingsdlgNoFailuresRecorded;

  /// No description provided for @settingsdlgAllTrackedHealthy.
  ///
  /// In en, this message translates to:
  /// **'all {entriesLength} tracked healthy'**
  String settingsdlgAllTrackedHealthy(String entriesLength);

  /// No description provided for @settingsdlgDegraded.
  ///
  /// In en, this message translates to:
  /// **'{degradedLength}/{entriesLength} degraded'**
  String settingsdlgDegraded(String degradedLength, String entriesLength);

  /// No description provided for @settingsdlgProviders.
  ///
  /// In en, this message translates to:
  /// **'providers'**
  String get settingsdlgProviders;

  /// No description provided for @settingsdlgAddProvider.
  ///
  /// In en, this message translates to:
  /// **'Add provider'**
  String get settingsdlgAddProvider;

  /// No description provided for @settingsdlgEditProvider.
  ///
  /// In en, this message translates to:
  /// **'Edit provider'**
  String get settingsdlgEditProvider;

  /// No description provided for @settingsdlgUseRrggbbFormat.
  ///
  /// In en, this message translates to:
  /// **'Use #RRGGBB format'**
  String get settingsdlgUseRrggbbFormat;

  /// No description provided for @settingsdlgThemeJsonCopiedToClipboard.
  ///
  /// In en, this message translates to:
  /// **'Theme JSON copied to clipboard'**
  String get settingsdlgThemeJsonCopiedToClipboard;

  /// No description provided for @settingsdlgThemeImported.
  ///
  /// In en, this message translates to:
  /// **'Theme imported'**
  String get settingsdlgThemeImported;

  /// No description provided for @settingsdlgInvalidJson.
  ///
  /// In en, this message translates to:
  /// **'Invalid JSON: {eMessage}'**
  String settingsdlgInvalidJson(String eMessage);

  /// No description provided for @settingsdlgContrast.
  ///
  /// In en, this message translates to:
  /// **'Contrast'**
  String get settingsdlgContrast;

  /// No description provided for @settingsdlgStrongerBordersAndHigherText.
  ///
  /// In en, this message translates to:
  /// **'Stronger borders and higher text contrast'**
  String get settingsdlgStrongerBordersAndHigherText;

  /// No description provided for @settingsdlgStandard.
  ///
  /// In en, this message translates to:
  /// **'Standard'**
  String get settingsdlgStandard;

  /// No description provided for @settingsdlgHigh.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get settingsdlgHigh;

  /// No description provided for @settingsdlgReduceMotion.
  ///
  /// In en, this message translates to:
  /// **'Reduce motion'**
  String get settingsdlgReduceMotion;

  /// No description provided for @settingsdlgDisableNonEssentialAnimationsAnd.
  ///
  /// In en, this message translates to:
  /// **'Disable non-essential animations and page transitions'**
  String get settingsdlgDisableNonEssentialAnimationsAnd;

  /// No description provided for @settingsdlgAccentColor.
  ///
  /// In en, this message translates to:
  /// **'Accent color'**
  String get settingsdlgAccentColor;

  /// No description provided for @settingsdlgCustomHex.
  ///
  /// In en, this message translates to:
  /// **'Custom hex'**
  String get settingsdlgCustomHex;

  /// No description provided for @settingsdlgApply.
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get settingsdlgApply;

  /// No description provided for @settingsdlgUiFont.
  ///
  /// In en, this message translates to:
  /// **'UI font'**
  String get settingsdlgUiFont;

  /// No description provided for @settingsdlgSystemDefault.
  ///
  /// In en, this message translates to:
  /// **'System default'**
  String get settingsdlgSystemDefault;

  /// No description provided for @settingsdlgCodeFont.
  ///
  /// In en, this message translates to:
  /// **'Code font'**
  String get settingsdlgCodeFont;

  /// No description provided for @settingsdlgCodeFontSize.
  ///
  /// In en, this message translates to:
  /// **'Code font size'**
  String get settingsdlgCodeFontSize;

  /// No description provided for @settingsdlgDecrease.
  ///
  /// In en, this message translates to:
  /// **'Decrease'**
  String get settingsdlgDecrease;

  /// No description provided for @settingsdlgIncrease.
  ///
  /// In en, this message translates to:
  /// **'Increase'**
  String get settingsdlgIncrease;

  /// No description provided for @settingsdlgImportJson.
  ///
  /// In en, this message translates to:
  /// **'Import JSON'**
  String get settingsdlgImportJson;

  /// No description provided for @settingsdlgExportJson.
  ///
  /// In en, this message translates to:
  /// **'Export JSON'**
  String get settingsdlgExportJson;

  /// No description provided for @settingsdlgResetDefaults.
  ///
  /// In en, this message translates to:
  /// **'Reset defaults'**
  String get settingsdlgResetDefaults;

  /// No description provided for @settingsdlgPrimary.
  ///
  /// In en, this message translates to:
  /// **'Primary'**
  String get settingsdlgPrimary;

  /// No description provided for @settingsdlgShapeTheNextStep.
  ///
  /// In en, this message translates to:
  /// **'Shape the next step'**
  String get settingsdlgShapeTheNextStep;

  /// No description provided for @settingsdlgReadyWhenYouAreHere.
  ///
  /// In en, this message translates to:
  /// **'Ready when you are — here is the plan.'**
  String get settingsdlgReadyWhenYouAreHere;

  /// No description provided for @settingsdlgImportThemeJson.
  ///
  /// In en, this message translates to:
  /// **'Import theme JSON'**
  String get settingsdlgImportThemeJson;

  /// No description provided for @settingsdlgImport.
  ///
  /// In en, this message translates to:
  /// **'Import'**
  String get settingsdlgImport;

  /// No description provided for @wbPageWindowIsTooNarrowTo.
  ///
  /// In en, this message translates to:
  /// **'Window is too narrow to show the sidebar'**
  String get wbPageWindowIsTooNarrowTo;

  /// No description provided for @wbPageHostIsNotConnected.
  ///
  /// In en, this message translates to:
  /// **'Host is not connected'**
  String get wbPageHostIsNotConnected;

  /// No description provided for @wbPageWindow.
  ///
  /// In en, this message translates to:
  /// **'Window'**
  String get wbPageWindow;

  /// No description provided for @wbPageResizeSidebar.
  ///
  /// In en, this message translates to:
  /// **'Resize sidebar'**
  String get wbPageResizeSidebar;

  /// No description provided for @wbPageResizeInspector.
  ///
  /// In en, this message translates to:
  /// **'Resize inspector'**
  String get wbPageResizeInspector;

  /// No description provided for @cmddlgActions.
  ///
  /// In en, this message translates to:
  /// **'Actions'**
  String get cmddlgActions;

  /// No description provided for @cmddlgNewReplaySession.
  ///
  /// In en, this message translates to:
  /// **'New replay session'**
  String get cmddlgNewReplaySession;

  /// No description provided for @cmddlgOpenFiles.
  ///
  /// In en, this message translates to:
  /// **'Open Files'**
  String get cmddlgOpenFiles;

  /// No description provided for @cmddlgOpenBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open Browser'**
  String get cmddlgOpenBrowser;

  /// No description provided for @cmddlgExportSessionAsMarkdownReport.
  ///
  /// In en, this message translates to:
  /// **'Export session as Markdown report'**
  String get cmddlgExportSessionAsMarkdownReport;

  /// No description provided for @cmddlgSessions.
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get cmddlgSessions;

  /// No description provided for @cmddlgUntitledSession.
  ///
  /// In en, this message translates to:
  /// **'Untitled session'**
  String get cmddlgUntitledSession;

  /// No description provided for @cmddlgSkills.
  ///
  /// In en, this message translates to:
  /// **'Skills'**
  String get cmddlgSkills;

  /// No description provided for @cmddlgFiles.
  ///
  /// In en, this message translates to:
  /// **'Files'**
  String get cmddlgFiles;

  /// No description provided for @cmddlgMessages.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get cmddlgMessages;

  /// No description provided for @cmddlgMessageResult.
  ///
  /// In en, this message translates to:
  /// **'Message result'**
  String get cmddlgMessageResult;

  /// No description provided for @cmddlgUser.
  ///
  /// In en, this message translates to:
  /// **'User'**
  String get cmddlgUser;

  /// No description provided for @cmddlgAssistant.
  ///
  /// In en, this message translates to:
  /// **'Assistant'**
  String get cmddlgAssistant;

  /// No description provided for @cmddlgTitles.
  ///
  /// In en, this message translates to:
  /// **'Titles'**
  String get cmddlgTitles;

  /// No description provided for @cmddlgNoMatchingCommands.
  ///
  /// In en, this message translates to:
  /// **'No matching commands'**
  String get cmddlgNoMatchingCommands;

  /// No description provided for @cmddlgLoadingMessages.
  ///
  /// In en, this message translates to:
  /// **'Loading messages…'**
  String get cmddlgLoadingMessages;

  /// No description provided for @cmddlgLoadMoreMessages.
  ///
  /// In en, this message translates to:
  /// **'Load more messages'**
  String get cmddlgLoadMoreMessages;

  /// No description provided for @cmddlgSelectOpenEscClose.
  ///
  /// In en, this message translates to:
  /// **'↑↓ Select · ⏎ Open · esc Close'**
  String get cmddlgSelectOpenEscClose;

  /// No description provided for @cmddlgResults.
  ///
  /// In en, this message translates to:
  /// **'{entriesLength} results'**
  String cmddlgResults(String entriesLength);

  /// No description provided for @cmpSwitchPresetToPlanMode.
  ///
  /// In en, this message translates to:
  /// **'Switch preset to plan mode'**
  String get cmpSwitchPresetToPlanMode;

  /// No description provided for @cmpSwitchPresetToBuildMode.
  ///
  /// In en, this message translates to:
  /// **'Switch preset to build mode'**
  String get cmpSwitchPresetToBuildMode;

  /// No description provided for @cmpCompactConversationContext.
  ///
  /// In en, this message translates to:
  /// **'Compact conversation context'**
  String get cmpCompactConversationContext;

  /// No description provided for @cmpCreateADryRunSession.
  ///
  /// In en, this message translates to:
  /// **'Create a dry-run session'**
  String get cmpCreateADryRunSession;

  /// No description provided for @cmpCreateAReplaySession.
  ///
  /// In en, this message translates to:
  /// **'Create a replay session'**
  String get cmpCreateAReplaySession;

  /// No description provided for @cmpCreateANewSession.
  ///
  /// In en, this message translates to:
  /// **'Create a new session'**
  String get cmpCreateANewSession;

  /// No description provided for @cmpSkill.
  ///
  /// In en, this message translates to:
  /// **'Skill'**
  String get cmpSkill;

  /// No description provided for @cmpAttachmentSkipped.
  ///
  /// In en, this message translates to:
  /// **'Attachment \"{name}\" skipped: {reason}'**
  String cmpAttachmentSkipped(String name, String reason);

  /// No description provided for @cmpUnsupportedType.
  ///
  /// In en, this message translates to:
  /// **'unsupported type {mime}'**
  String cmpUnsupportedType(String mime);

  /// No description provided for @cmpExceeds10MbLimit.
  ///
  /// In en, this message translates to:
  /// **'exceeds 10 MB limit'**
  String get cmpExceeds10MbLimit;

  /// No description provided for @cmpUnableToOpenFilePicker.
  ///
  /// In en, this message translates to:
  /// **'Unable to open file picker'**
  String get cmpUnableToOpenFilePicker;

  /// No description provided for @cmpSendFailedDraftRestored.
  ///
  /// In en, this message translates to:
  /// **'Send failed — draft restored'**
  String get cmpSendFailedDraftRestored;

  /// No description provided for @cmpNoMatchingWorkspaceFiles.
  ///
  /// In en, this message translates to:
  /// **'No matching workspace files'**
  String get cmpNoMatchingWorkspaceFiles;

  /// No description provided for @cmpNewReplaySession.
  ///
  /// In en, this message translates to:
  /// **'New Replay Session'**
  String get cmpNewReplaySession;

  /// No description provided for @cmpAttachFiles.
  ///
  /// In en, this message translates to:
  /// **'Attach files…'**
  String get cmpAttachFiles;

  /// No description provided for @cmpMode.
  ///
  /// In en, this message translates to:
  /// **'Mode'**
  String get cmpMode;

  /// No description provided for @cmpBuild.
  ///
  /// In en, this message translates to:
  /// **'Build'**
  String get cmpBuild;

  /// No description provided for @cmpEditFilesAndRunTools.
  ///
  /// In en, this message translates to:
  /// **'Edit files and run tools'**
  String get cmpEditFilesAndRunTools;

  /// No description provided for @cmpPlan.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get cmpPlan;

  /// No description provided for @cmpReadOnlyPlanningMode.
  ///
  /// In en, this message translates to:
  /// **'Read-only planning mode'**
  String get cmpReadOnlyPlanningMode;

  /// No description provided for @cmpApproval.
  ///
  /// In en, this message translates to:
  /// **'Approval'**
  String get cmpApproval;

  /// No description provided for @cmpAsk.
  ///
  /// In en, this message translates to:
  /// **'Ask'**
  String get cmpAsk;

  /// No description provided for @cmpConfirmBeforeSensitiveOps.
  ///
  /// In en, this message translates to:
  /// **'Confirm before sensitive ops'**
  String get cmpConfirmBeforeSensitiveOps;

  /// No description provided for @cmpNeverAskDeny.
  ///
  /// In en, this message translates to:
  /// **'Never ask (deny)'**
  String get cmpNeverAskDeny;

  /// No description provided for @cmpApprovalRequiredActionsAreRejected.
  ///
  /// In en, this message translates to:
  /// **'Approval-required actions are rejected without prompting'**
  String get cmpApprovalRequiredActionsAreRejected;

  /// No description provided for @cmpDeny.
  ///
  /// In en, this message translates to:
  /// **'Deny'**
  String get cmpDeny;

  /// No description provided for @cmpDelivery.
  ///
  /// In en, this message translates to:
  /// **'Delivery'**
  String get cmpDelivery;

  /// No description provided for @cmpSteer.
  ///
  /// In en, this message translates to:
  /// **'Steer'**
  String get cmpSteer;

  /// No description provided for @cmpInterruptAndGuideNow.
  ///
  /// In en, this message translates to:
  /// **'Interrupt and guide now'**
  String get cmpInterruptAndGuideNow;

  /// No description provided for @cmpQueue.
  ///
  /// In en, this message translates to:
  /// **'Queue'**
  String get cmpQueue;

  /// No description provided for @cmpWaitForCurrentTurnTo.
  ///
  /// In en, this message translates to:
  /// **'Wait for current turn to finish'**
  String get cmpWaitForCurrentTurnTo;

  /// No description provided for @cmpReasoningEffortHigherIsSlower.
  ///
  /// In en, this message translates to:
  /// **'Reasoning effort: higher is slower, usually more stable'**
  String get cmpReasoningEffortHigherIsSlower;

  /// No description provided for @cmpReasoningEffort.
  ///
  /// In en, this message translates to:
  /// **'Reasoning effort'**
  String get cmpReasoningEffort;

  /// No description provided for @cmpAuto.
  ///
  /// In en, this message translates to:
  /// **'Auto'**
  String get cmpAuto;

  /// No description provided for @cmpModelDefault.
  ///
  /// In en, this message translates to:
  /// **'Model default'**
  String get cmpModelDefault;

  /// No description provided for @cmpOff.
  ///
  /// In en, this message translates to:
  /// **'Off'**
  String get cmpOff;

  /// No description provided for @cmpFastestReply.
  ///
  /// In en, this message translates to:
  /// **'Fastest reply'**
  String get cmpFastestReply;

  /// No description provided for @cmpLow.
  ///
  /// In en, this message translates to:
  /// **'Low'**
  String get cmpLow;

  /// No description provided for @cmpLightThinking.
  ///
  /// In en, this message translates to:
  /// **'Light thinking'**
  String get cmpLightThinking;

  /// No description provided for @cmpMedium.
  ///
  /// In en, this message translates to:
  /// **'Medium'**
  String get cmpMedium;

  /// No description provided for @cmpBalancedDepth.
  ///
  /// In en, this message translates to:
  /// **'Balanced depth'**
  String get cmpBalancedDepth;

  /// No description provided for @cmpHigh.
  ///
  /// In en, this message translates to:
  /// **'High'**
  String get cmpHigh;

  /// No description provided for @cmpDeepReasoning.
  ///
  /// In en, this message translates to:
  /// **'Deep reasoning'**
  String get cmpDeepReasoning;

  /// No description provided for @cmpMax.
  ///
  /// In en, this message translates to:
  /// **'Max'**
  String get cmpMax;

  /// No description provided for @cmpMaximumBudget.
  ///
  /// In en, this message translates to:
  /// **'Maximum budget'**
  String get cmpMaximumBudget;

  /// No description provided for @cmpReasoning.
  ///
  /// In en, this message translates to:
  /// **'Reasoning: {valueLabel}'**
  String cmpReasoning(String valueLabel);

  /// No description provided for @cmpSwitchWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Switch workspace'**
  String get cmpSwitchWorkspace;

  /// No description provided for @cmpContextWindowLimitTok.
  ///
  /// In en, this message translates to:
  /// **'Context window limit: {contextLimit} tok'**
  String cmpContextWindowLimitTok(String contextLimit);

  /// No description provided for @cmpTotalCacheNA.
  ///
  /// In en, this message translates to:
  /// **'Total {totalTokensText} · Cache n/a'**
  String cmpTotalCacheNA(String totalTokensText);

  /// No description provided for @cmpctrlStartingHost.
  ///
  /// In en, this message translates to:
  /// **'Starting host…'**
  String get cmpctrlStartingHost;

  /// No description provided for @cmpctrlStartingLocalHost.
  ///
  /// In en, this message translates to:
  /// **'Starting local host'**
  String get cmpctrlStartingLocalHost;

  /// No description provided for @cmpctrlResponseTimeout.
  ///
  /// In en, this message translates to:
  /// **'{endpointLabel} · Response timeout'**
  String cmpctrlResponseTimeout(String endpointLabel);

  /// No description provided for @cmpctrlConnectionIssue.
  ///
  /// In en, this message translates to:
  /// **'{endpointLabel} · Connection issue'**
  String cmpctrlConnectionIssue(String endpointLabel);

  /// No description provided for @cmpctrlLocalConnected.
  ///
  /// In en, this message translates to:
  /// **'Local · Connected'**
  String get cmpctrlLocalConnected;

  /// No description provided for @cmpctrlHostConnection.
  ///
  /// In en, this message translates to:
  /// **'Host connection'**
  String get cmpctrlHostConnection;

  /// No description provided for @cmpctrlHostOffline.
  ///
  /// In en, this message translates to:
  /// **'Host offline'**
  String get cmpctrlHostOffline;

  /// No description provided for @cmpPickersNoConfiguredModelsAddA.
  ///
  /// In en, this message translates to:
  /// **'No configured models. Add a provider key in Settings.'**
  String get cmpPickersNoConfiguredModelsAddA;

  /// No description provided for @cmpPickersContextDetails.
  ///
  /// In en, this message translates to:
  /// **'Context details'**
  String get cmpPickersContextDetails;

  /// No description provided for @cmpPickersContext.
  ///
  /// In en, this message translates to:
  /// **'Context {usagePct}%'**
  String cmpPickersContext(String usagePct);

  /// No description provided for @contextBreakdownDlgContextBreakdown.
  ///
  /// In en, this message translates to:
  /// **'Context Breakdown'**
  String get contextBreakdownDlgContextBreakdown;

  /// No description provided for @contextBreakdownDlgCurrentWindow.
  ///
  /// In en, this message translates to:
  /// **'Current window'**
  String get contextBreakdownDlgCurrentWindow;

  /// No description provided for @contextBreakdownDlgUsedInWindow.
  ///
  /// In en, this message translates to:
  /// **'Used in window'**
  String get contextBreakdownDlgUsedInWindow;

  /// No description provided for @contextBreakdownDlgRemainingWindow.
  ///
  /// In en, this message translates to:
  /// **'Remaining window'**
  String get contextBreakdownDlgRemainingWindow;

  /// No description provided for @contextBreakdownDlgSessionCumulative.
  ///
  /// In en, this message translates to:
  /// **'Session cumulative'**
  String get contextBreakdownDlgSessionCumulative;

  /// No description provided for @contextBreakdownDlgCacheRead.
  ///
  /// In en, this message translates to:
  /// **'Cache read'**
  String get contextBreakdownDlgCacheRead;

  /// No description provided for @contextBreakdownDlgCacheWrite.
  ///
  /// In en, this message translates to:
  /// **'Cache write'**
  String get contextBreakdownDlgCacheWrite;

  /// No description provided for @contextBreakdownDlgFreshInput.
  ///
  /// In en, this message translates to:
  /// **'Fresh input'**
  String get contextBreakdownDlgFreshInput;

  /// No description provided for @contextBreakdownDlgModelOutput.
  ///
  /// In en, this message translates to:
  /// **'Model output'**
  String get contextBreakdownDlgModelOutput;

  /// No description provided for @contextBreakdownDlgCost.
  ///
  /// In en, this message translates to:
  /// **'cost'**
  String get contextBreakdownDlgCost;

  /// No description provided for @contextBreakdownDlgCacheHit.
  ///
  /// In en, this message translates to:
  /// **'cache hit'**
  String get contextBreakdownDlgCacheHit;

  /// No description provided for @contextBreakdownDlgCompactions.
  ///
  /// In en, this message translates to:
  /// **'compactions'**
  String get contextBreakdownDlgCompactions;

  /// No description provided for @contextBreakdownDlgSeriesStarts.
  ///
  /// In en, this message translates to:
  /// **'series starts'**
  String get contextBreakdownDlgSeriesStarts;

  /// No description provided for @contextBreakdownDlgToolCalls.
  ///
  /// In en, this message translates to:
  /// **'tool calls'**
  String get contextBreakdownDlgToolCalls;

  /// No description provided for @contextBreakdownDlgEnabledSkills.
  ///
  /// In en, this message translates to:
  /// **'enabled skills'**
  String get contextBreakdownDlgEnabledSkills;

  /// No description provided for @filePreviewDlgNoFilePathAvailable.
  ///
  /// In en, this message translates to:
  /// **'No file path available'**
  String get filePreviewDlgNoFilePathAvailable;

  /// No description provided for @filePreviewDlgFileNotFoundOnDisk.
  ///
  /// In en, this message translates to:
  /// **'File not found on disk'**
  String get filePreviewDlgFileNotFoundOnDisk;

  /// No description provided for @filePreviewDlgTruncatedForPreview.
  ///
  /// In en, this message translates to:
  /// **'truncated for preview'**
  String get filePreviewDlgTruncatedForPreview;

  /// No description provided for @filePreviewDlgReferenceAddedToComposer.
  ///
  /// In en, this message translates to:
  /// **'Reference added to composer'**
  String get filePreviewDlgReferenceAddedToComposer;

  /// No description provided for @filePreviewDlgAddToChat.
  ///
  /// In en, this message translates to:
  /// **'Add to chat'**
  String get filePreviewDlgAddToChat;

  /// No description provided for @filePreviewDlgUnableToDecodeImage.
  ///
  /// In en, this message translates to:
  /// **'Unable to decode image'**
  String get filePreviewDlgUnableToDecodeImage;

  /// No description provided for @filePreviewDlgPdfHtmlPreviewsOpenIn.
  ///
  /// In en, this message translates to:
  /// **'PDF/HTML previews open in your default app.'**
  String get filePreviewDlgPdfHtmlPreviewsOpenIn;

  /// No description provided for @filePreviewDlgEmptyTable.
  ///
  /// In en, this message translates to:
  /// **'Empty table'**
  String get filePreviewDlgEmptyTable;

  /// No description provided for @filesTabNewFolder.
  ///
  /// In en, this message translates to:
  /// **'New folder'**
  String get filesTabNewFolder;

  /// No description provided for @filesTabNewFile.
  ///
  /// In en, this message translates to:
  /// **'New file'**
  String get filesTabNewFile;

  /// No description provided for @filesTabRenameMove.
  ///
  /// In en, this message translates to:
  /// **'Rename / move'**
  String get filesTabRenameMove;

  /// No description provided for @filesTabDelete.
  ///
  /// In en, this message translates to:
  /// **'Delete \"{relPath}\"?'**
  String filesTabDelete(String relPath);

  /// No description provided for @filesTabThisPermanentlyRemovesTheFile.
  ///
  /// In en, this message translates to:
  /// **'This permanently removes the file or directory from the workspace.'**
  String get filesTabThisPermanentlyRemovesTheFile;

  /// No description provided for @filesTabFilterFiles.
  ///
  /// In en, this message translates to:
  /// **'Filter files…'**
  String get filesTabFilterFiles;

  /// No description provided for @filesTabOpenAWorkspaceFirst.
  ///
  /// In en, this message translates to:
  /// **'Open a workspace first'**
  String get filesTabOpenAWorkspaceFirst;

  /// No description provided for @filesTabNoMatchingFiles.
  ///
  /// In en, this message translates to:
  /// **'No matching files'**
  String get filesTabNoMatchingFiles;

  /// No description provided for @filesTabChooseAProjectFolderTo.
  ///
  /// In en, this message translates to:
  /// **'Choose a project folder to browse and edit files.'**
  String get filesTabChooseAProjectFolderTo;

  /// No description provided for @filesTabTryADifferentFilterKeyword.
  ///
  /// In en, this message translates to:
  /// **'Try a different filter keyword or refresh.'**
  String get filesTabTryADifferentFilterKeyword;

  /// No description provided for @filesTabAddReference.
  ///
  /// In en, this message translates to:
  /// **'Add @ reference'**
  String get filesTabAddReference;

  /// No description provided for @filesTabCommitWorkspaceChanges.
  ///
  /// In en, this message translates to:
  /// **'Commit workspace changes'**
  String get filesTabCommitWorkspaceChanges;

  /// No description provided for @filesTabStagesAndCommitsAllUncommitted.
  ///
  /// In en, this message translates to:
  /// **'Stages and commits all uncommitted changes in this session workspace. Review the Uncommitted diff first.'**
  String get filesTabStagesAndCommitsAllUncommitted;

  /// No description provided for @filesTabCommitMessage.
  ///
  /// In en, this message translates to:
  /// **'Commit message'**
  String get filesTabCommitMessage;

  /// No description provided for @filesTabCommit.
  ///
  /// In en, this message translates to:
  /// **'Commit'**
  String get filesTabCommit;

  /// No description provided for @jobsTabBackgroundJobsAndTheirOutput.
  ///
  /// In en, this message translates to:
  /// **'Background jobs and their output appear here.'**
  String get jobsTabBackgroundJobsAndTheirOutput;

  /// No description provided for @jobsTabRunning.
  ///
  /// In en, this message translates to:
  /// **'running'**
  String get jobsTabRunning;

  /// No description provided for @jobsTabExited.
  ///
  /// In en, this message translates to:
  /// **'exited'**
  String get jobsTabExited;

  /// No description provided for @jobsTabKilled.
  ///
  /// In en, this message translates to:
  /// **'killed'**
  String get jobsTabKilled;

  /// No description provided for @jobsTabNewline.
  ///
  /// In en, this message translates to:
  /// **'↵ newline'**
  String get jobsTabNewline;

  /// No description provided for @reviewTabReviewComment.
  ///
  /// In en, this message translates to:
  /// **'Review comment'**
  String get reviewTabReviewComment;

  /// No description provided for @reviewTabDescribeTheIssueOrFollow.
  ///
  /// In en, this message translates to:
  /// **'Describe the issue or follow-up…'**
  String get reviewTabDescribeTheIssueOrFollow;

  /// No description provided for @reviewTabReviewCommentSaved.
  ///
  /// In en, this message translates to:
  /// **'Review comment saved'**
  String get reviewTabReviewCommentSaved;

  /// No description provided for @reviewTabCommentAddedToComposer.
  ///
  /// In en, this message translates to:
  /// **'Comment added to composer'**
  String get reviewTabCommentAddedToComposer;

  /// No description provided for @reviewTabReviewComments.
  ///
  /// In en, this message translates to:
  /// **'Review comments:\n'**
  String get reviewTabReviewComments;

  /// No description provided for @reviewTabReviewCommentsAddedToComposer.
  ///
  /// In en, this message translates to:
  /// **'{commentsLength} review comments added to composer'**
  String reviewTabReviewCommentsAddedToComposer(String commentsLength);

  /// No description provided for @reviewTabRevertThisFile.
  ///
  /// In en, this message translates to:
  /// **'Revert this file?'**
  String get reviewTabRevertThisFile;

  /// No description provided for @reviewTabStagesARevertOfTo.
  ///
  /// In en, this message translates to:
  /// **'Stages a revert of \"{path}\" to snapshot {arg2}. Other files stay unchanged; you can cancel before committing.'**
  String reviewTabStagesARevertOfTo(String path, String arg2);

  /// No description provided for @reviewTabStageFileRevert.
  ///
  /// In en, this message translates to:
  /// **'Stage file revert'**
  String get reviewTabStageFileRevert;

  /// No description provided for @reviewTabMergeWorktreeBack.
  ///
  /// In en, this message translates to:
  /// **'Merge worktree back?'**
  String get reviewTabMergeWorktreeBack;

  /// No description provided for @reviewTabMergeIntoInTheMain.
  ///
  /// In en, this message translates to:
  /// **'Merge {wtBranch} into {base} in {repoRoot}. The main repository must be clean and checked out on {base}; conflicts are rejected before touching it.'**
  String reviewTabMergeIntoInTheMain(
    String wtBranch,
    String base,
    String repoRoot,
  );

  /// No description provided for @reviewTabMerge.
  ///
  /// In en, this message translates to:
  /// **'Merge'**
  String get reviewTabMerge;

  /// No description provided for @reviewTabNoFilesChangedInThis.
  ///
  /// In en, this message translates to:
  /// **'No files changed in this turn'**
  String get reviewTabNoFilesChangedInThis;

  /// No description provided for @reviewTabNoFileChangesInThis.
  ///
  /// In en, this message translates to:
  /// **'No file changes in this session'**
  String get reviewTabNoFileChangesInThis;

  /// No description provided for @reviewTabNoUncommittedChanges.
  ///
  /// In en, this message translates to:
  /// **'No uncommitted changes'**
  String get reviewTabNoUncommittedChanges;

  /// No description provided for @reviewTabSwitchScopeAboveOrReview.
  ///
  /// In en, this message translates to:
  /// **'Switch scope above, or review changes in another scope.'**
  String get reviewTabSwitchScopeAboveOrReview;

  /// No description provided for @reviewTabViewUncommitted.
  ///
  /// In en, this message translates to:
  /// **'View uncommitted ({worktreeDirtyCount})'**
  String reviewTabViewUncommitted(String worktreeDirtyCount);

  /// No description provided for @reviewTabAddCommentToChat.
  ///
  /// In en, this message translates to:
  /// **'Add comment to chat'**
  String get reviewTabAddCommentToChat;

  /// No description provided for @reviewTabNoUncommittedChangesToCommit.
  ///
  /// In en, this message translates to:
  /// **'No uncommitted changes to commit'**
  String get reviewTabNoUncommittedChangesToCommit;

  /// No description provided for @reviewTabCommitChanges.
  ///
  /// In en, this message translates to:
  /// **'Commit changes'**
  String get reviewTabCommitChanges;

  /// No description provided for @reviewTabThisTurn.
  ///
  /// In en, this message translates to:
  /// **'This turn'**
  String get reviewTabThisTurn;

  /// No description provided for @reviewTabSession.
  ///
  /// In en, this message translates to:
  /// **'Session'**
  String get reviewTabSession;

  /// No description provided for @reviewTabUncommitted.
  ///
  /// In en, this message translates to:
  /// **'Uncommitted'**
  String get reviewTabUncommitted;

  /// No description provided for @reviewTabSnapshotHistory.
  ///
  /// In en, this message translates to:
  /// **'Snapshot history'**
  String get reviewTabSnapshotHistory;

  /// No description provided for @reviewTabNoSnapshots.
  ///
  /// In en, this message translates to:
  /// **'No snapshots'**
  String get reviewTabNoSnapshots;

  /// No description provided for @reviewTabSnapshotIdCopied.
  ///
  /// In en, this message translates to:
  /// **'Snapshot ID copied'**
  String get reviewTabSnapshotIdCopied;

  /// No description provided for @reviewTabWidenThePanel560pxTo.
  ///
  /// In en, this message translates to:
  /// **'Widen the panel (≥ 560px) to use split diff'**
  String get reviewTabWidenThePanel560pxTo;

  /// No description provided for @reviewTabDiffOutputWasTruncated1.
  ///
  /// In en, this message translates to:
  /// **'Diff output was truncated (1 MB limit). Review the rest in your editor or narrow the scope.'**
  String get reviewTabDiffOutputWasTruncated1;

  /// No description provided for @reviewTabUntrackedFiles.
  ///
  /// In en, this message translates to:
  /// **'Untracked files ({untrackedpathsLength})'**
  String reviewTabUntrackedFiles(String untrackedpathsLength);

  /// No description provided for @reviewTabSendToChat.
  ///
  /// In en, this message translates to:
  /// **'Send to chat'**
  String get reviewTabSendToChat;

  /// No description provided for @reviewTabFileActions.
  ///
  /// In en, this message translates to:
  /// **'File actions'**
  String get reviewTabFileActions;

  /// No description provided for @reviewTabRevertFileToSnapshot.
  ///
  /// In en, this message translates to:
  /// **'Revert file to snapshot'**
  String get reviewTabRevertFileToSnapshot;

  /// No description provided for @reviewTabCopyFileDiff.
  ///
  /// In en, this message translates to:
  /// **'Copy file diff'**
  String get reviewTabCopyFileDiff;

  /// No description provided for @reviewTabAddReviewComment.
  ///
  /// In en, this message translates to:
  /// **'Add review comment'**
  String get reviewTabAddReviewComment;

  /// No description provided for @reviewTabPreviewFile.
  ///
  /// In en, this message translates to:
  /// **'Preview file'**
  String get reviewTabPreviewFile;

  /// No description provided for @reviewTabFileDiffCopied.
  ///
  /// In en, this message translates to:
  /// **'File diff copied'**
  String get reviewTabFileDiffCopied;

  /// No description provided for @inspFileViewerFileNotFoundOnDisk.
  ///
  /// In en, this message translates to:
  /// **'File not found on disk'**
  String get inspFileViewerFileNotFoundOnDisk;

  /// No description provided for @inspFileViewerDiscardUnsavedChanges.
  ///
  /// In en, this message translates to:
  /// **'Discard unsaved changes?'**
  String get inspFileViewerDiscardUnsavedChanges;

  /// No description provided for @inspFileViewerYouHaveUnsavedEditsIn.
  ///
  /// In en, this message translates to:
  /// **'You have unsaved edits in \"{relativePath}\".'**
  String inspFileViewerYouHaveUnsavedEditsIn(String relativePath);

  /// No description provided for @inspFileViewerDiscard.
  ///
  /// In en, this message translates to:
  /// **'Discard'**
  String get inspFileViewerDiscard;

  /// No description provided for @inspFileViewerFileSaved.
  ///
  /// In en, this message translates to:
  /// **'File saved'**
  String get inspFileViewerFileSaved;

  /// No description provided for @inspFileViewerSaveFailed.
  ///
  /// In en, this message translates to:
  /// **'Save failed: {e}'**
  String inspFileViewerSaveFailed(String e);

  /// No description provided for @inspFileViewerBackToFiles.
  ///
  /// In en, this message translates to:
  /// **'Back to files'**
  String get inspFileViewerBackToFiles;

  /// No description provided for @inspFileViewerEditInline.
  ///
  /// In en, this message translates to:
  /// **'Edit inline'**
  String get inspFileViewerEditInline;

  /// No description provided for @inspFileViewerOpenInDialog.
  ///
  /// In en, this message translates to:
  /// **'Open in dialog'**
  String get inspFileViewerOpenInDialog;

  /// No description provided for @inspFileViewerPreviewTruncatedAt200Kb.
  ///
  /// In en, this message translates to:
  /// **'Preview truncated at 200 KB (read-only)'**
  String get inspFileViewerPreviewTruncatedAt200Kb;

  /// No description provided for @inspPreviewTabOnlyHttpAndHttpsUrls.
  ///
  /// In en, this message translates to:
  /// **'Only http:// and https:// URLs are supported in Preview.'**
  String get inspPreviewTabOnlyHttpAndHttpsUrls;

  /// No description provided for @inspPreviewTabBack.
  ///
  /// In en, this message translates to:
  /// **'Back'**
  String get inspPreviewTabBack;

  /// No description provided for @inspPreviewTabForward.
  ///
  /// In en, this message translates to:
  /// **'Forward'**
  String get inspPreviewTabForward;

  /// No description provided for @inspPreviewTabHttpLocalhost3000.
  ///
  /// In en, this message translates to:
  /// **'http://localhost:3000'**
  String get inspPreviewTabHttpLocalhost3000;

  /// No description provided for @inspPreviewTabCopyUrl.
  ///
  /// In en, this message translates to:
  /// **'Copy URL'**
  String get inspPreviewTabCopyUrl;

  /// No description provided for @inspPreviewTabOpenInExternalBrowser.
  ///
  /// In en, this message translates to:
  /// **'Open in external browser'**
  String get inspPreviewTabOpenInExternalBrowser;

  /// No description provided for @inspPreviewTabDismiss.
  ///
  /// In en, this message translates to:
  /// **'Dismiss'**
  String get inspPreviewTabDismiss;

  /// No description provided for @inspPreviewTabPreviewUnavailable.
  ///
  /// In en, this message translates to:
  /// **'Preview unavailable'**
  String get inspPreviewTabPreviewUnavailable;

  /// No description provided for @inspPreviewTabEmbeddedWebviewIsAvailableIn.
  ///
  /// In en, this message translates to:
  /// **'Embedded WebView is available in the macOS desktop app.'**
  String get inspPreviewTabEmbeddedWebviewIsAvailableIn;

  /// No description provided for @inspPreviewTabPreviewALiveAppOr.
  ///
  /// In en, this message translates to:
  /// **'Preview a live app or URL'**
  String get inspPreviewTabPreviewALiveAppOr;

  /// No description provided for @inspPreviewTabEnterAUrlAboveOr.
  ///
  /// In en, this message translates to:
  /// **'Enter a URL above or start a dev server in the Terminal tab.'**
  String get inspPreviewTabEnterAUrlAboveOr;

  /// No description provided for @inspShellNewTab.
  ///
  /// In en, this message translates to:
  /// **'New tab'**
  String get inspShellNewTab;

  /// No description provided for @inspShellCloseTab.
  ///
  /// In en, this message translates to:
  /// **'Close tab'**
  String get inspShellCloseTab;

  /// No description provided for @inspTabSpecNewTab.
  ///
  /// In en, this message translates to:
  /// **'New Tab'**
  String get inspTabSpecNewTab;

  /// No description provided for @inspTabSpecReview.
  ///
  /// In en, this message translates to:
  /// **'Review'**
  String get inspTabSpecReview;

  /// No description provided for @inspTabSpecTerminal.
  ///
  /// In en, this message translates to:
  /// **'Terminal'**
  String get inspTabSpecTerminal;

  /// No description provided for @inspTabSpecBrowser.
  ///
  /// In en, this message translates to:
  /// **'Browser'**
  String get inspTabSpecBrowser;

  /// No description provided for @inspTerminalTabShell.
  ///
  /// In en, this message translates to:
  /// **'Shell'**
  String get inspTerminalTabShell;

  /// No description provided for @inspTerminalTabAgents.
  ///
  /// In en, this message translates to:
  /// **'Agents'**
  String get inspTerminalTabAgents;

  /// No description provided for @inspTerminalTabNoActiveSession.
  ///
  /// In en, this message translates to:
  /// **'No active session'**
  String get inspTerminalTabNoActiveSession;

  /// No description provided for @inspTerminalTabSelectASessionToView.
  ///
  /// In en, this message translates to:
  /// **'Select a session to view subagent runs.'**
  String get inspTerminalTabSelectASessionToView;

  /// No description provided for @inspTerminalTabFailedToLoadSubagents.
  ///
  /// In en, this message translates to:
  /// **'Failed to load subagents'**
  String get inspTerminalTabFailedToLoadSubagents;

  /// No description provided for @inspTerminalTabNoSubagentRunsYet.
  ///
  /// In en, this message translates to:
  /// **'No subagent runs yet'**
  String get inspTerminalTabNoSubagentRunsYet;

  /// No description provided for @inspTerminalTabParallelAndDelegatedSubagentRuns.
  ///
  /// In en, this message translates to:
  /// **'Parallel and delegated subagent runs for this session will appear here.'**
  String get inspTerminalTabParallelAndDelegatedSubagentRuns;

  /// No description provided for @inspTerminalTabStartedNewShellSession.
  ///
  /// In en, this message translates to:
  /// **'Started new shell session'**
  String get inspTerminalTabStartedNewShellSession;

  /// No description provided for @inspTerminalTabNoActiveSession2.
  ///
  /// In en, this message translates to:
  /// **'No active session'**
  String get inspTerminalTabNoActiveSession2;

  /// No description provided for @inspTerminalTabSelectASessionToOpen.
  ///
  /// In en, this message translates to:
  /// **'Select a session to open an interactive shell.'**
  String get inspTerminalTabSelectASessionToOpen;

  /// No description provided for @inspTerminalTabConnectingShell.
  ///
  /// In en, this message translates to:
  /// **'Connecting shell…'**
  String get inspTerminalTabConnectingShell;

  /// No description provided for @inspTerminalTabExited.
  ///
  /// In en, this message translates to:
  /// **'exited'**
  String get inspTerminalTabExited;

  /// No description provided for @inspTerminalTabClearTerminal.
  ///
  /// In en, this message translates to:
  /// **'Clear terminal'**
  String get inspTerminalTabClearTerminal;

  /// No description provided for @inspTerminalTabNewRestartShell.
  ///
  /// In en, this message translates to:
  /// **'New / restart shell'**
  String get inspTerminalTabNewRestartShell;

  /// No description provided for @interactionDockActionRequiresYourApproval.
  ///
  /// In en, this message translates to:
  /// **'Action requires your approval'**
  String get interactionDockActionRequiresYourApproval;

  /// No description provided for @interactionDockAllow.
  ///
  /// In en, this message translates to:
  /// **'allow'**
  String get interactionDockAllow;

  /// No description provided for @interactionDockAlways.
  ///
  /// In en, this message translates to:
  /// **'always'**
  String get interactionDockAlways;

  /// No description provided for @interactionDockDeny.
  ///
  /// In en, this message translates to:
  /// **'deny'**
  String get interactionDockDeny;

  /// No description provided for @interactionDockCardsCopied.
  ///
  /// In en, this message translates to:
  /// **'Copied'**
  String get interactionDockCardsCopied;

  /// No description provided for @interactionDockCardsCopyResource.
  ///
  /// In en, this message translates to:
  /// **'Copy resource'**
  String get interactionDockCardsCopyResource;

  /// No description provided for @interactionDockCardsRiskExecDelete.
  ///
  /// In en, this message translates to:
  /// **'Risk: exec/delete'**
  String get interactionDockCardsRiskExecDelete;

  /// No description provided for @interactionDockCardsRiskNetwork.
  ///
  /// In en, this message translates to:
  /// **'Risk: network'**
  String get interactionDockCardsRiskNetwork;

  /// No description provided for @interactionDockCardsRiskWrite.
  ///
  /// In en, this message translates to:
  /// **'Risk: write'**
  String get interactionDockCardsRiskWrite;

  /// No description provided for @interactionDockCardsRiskReview.
  ///
  /// In en, this message translates to:
  /// **'Risk: review'**
  String get interactionDockCardsRiskReview;

  /// No description provided for @interactionDockCardsReason.
  ///
  /// In en, this message translates to:
  /// **'Reason'**
  String get interactionDockCardsReason;

  /// No description provided for @interactionDockCardsSingleChoice.
  ///
  /// In en, this message translates to:
  /// **'Single choice'**
  String get interactionDockCardsSingleChoice;

  /// No description provided for @interactionDockCardsMultiSelect.
  ///
  /// In en, this message translates to:
  /// **'Multi-select'**
  String get interactionDockCardsMultiSelect;

  /// No description provided for @keyboardShortcutsDlgSearchInConversation.
  ///
  /// In en, this message translates to:
  /// **'Search in conversation'**
  String get keyboardShortcutsDlgSearchInConversation;

  /// No description provided for @keyboardShortcutsDlgInspectorNewTabReviewTermina.
  ///
  /// In en, this message translates to:
  /// **'Inspector: New Tab / Review / Terminal / Files / Browser'**
  String get keyboardShortcutsDlgInspectorNewTabReviewTermina;

  /// No description provided for @keyboardShortcutsDlgToggleInspector.
  ///
  /// In en, this message translates to:
  /// **'Toggle inspector'**
  String get keyboardShortcutsDlgToggleInspector;

  /// No description provided for @keyboardShortcutsDlgGlobalQuickComposer.
  ///
  /// In en, this message translates to:
  /// **'Global quick composer'**
  String get keyboardShortcutsDlgGlobalQuickComposer;

  /// No description provided for @keyboardShortcutsDlgAllowTheFirstPendingApproval.
  ///
  /// In en, this message translates to:
  /// **'Allow the first pending approval'**
  String get keyboardShortcutsDlgAllowTheFirstPendingApproval;

  /// No description provided for @keyboardShortcutsDlgAlwaysAllowTheFirstPending.
  ///
  /// In en, this message translates to:
  /// **'Always allow the first pending approval'**
  String get keyboardShortcutsDlgAlwaysAllowTheFirstPending;

  /// No description provided for @keyboardShortcutsDlgDenyTheFirstPendingApproval.
  ///
  /// In en, this message translates to:
  /// **'Deny the first pending approval'**
  String get keyboardShortcutsDlgDenyTheFirstPendingApproval;

  /// No description provided for @keyboardShortcutsDlgShortcutHelp.
  ///
  /// In en, this message translates to:
  /// **'Shortcut help'**
  String get keyboardShortcutsDlgShortcutHelp;

  /// No description provided for @keyboardShortcutsDlgKeyboardShortcuts.
  ///
  /// In en, this message translates to:
  /// **'Keyboard shortcuts'**
  String get keyboardShortcutsDlgKeyboardShortcuts;

  /// No description provided for @mermaidPreviewMermaidPreviewSupportsFlowchartGra.
  ///
  /// In en, this message translates to:
  /// **'Mermaid preview supports flowchart/graph diagrams. Showing source only.'**
  String get mermaidPreviewMermaidPreviewSupportsFlowchartGra;

  /// No description provided for @mermaidPreviewMermaidFlowchartPreview.
  ///
  /// In en, this message translates to:
  /// **'Mermaid flowchart preview'**
  String get mermaidPreviewMermaidFlowchartPreview;

  /// No description provided for @newSessionDlgWorkspacePathIsRequired.
  ///
  /// In en, this message translates to:
  /// **'Workspace path is required'**
  String get newSessionDlgWorkspacePathIsRequired;

  /// No description provided for @newSessionDlgWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Workspace'**
  String get newSessionDlgWorkspace;

  /// No description provided for @newSessionDlgWorktreeIsolation.
  ///
  /// In en, this message translates to:
  /// **'Worktree isolation'**
  String get newSessionDlgWorktreeIsolation;

  /// No description provided for @newSessionDlgSeparateGitBranchDirectory.
  ///
  /// In en, this message translates to:
  /// **'Separate git branch & directory'**
  String get newSessionDlgSeparateGitBranchDirectory;

  /// No description provided for @newSessionDlgPreset.
  ///
  /// In en, this message translates to:
  /// **'Preset'**
  String get newSessionDlgPreset;

  /// No description provided for @newSessionDlgApprovalRequiredActionsAreRejected.
  ///
  /// In en, this message translates to:
  /// **'Approval-required actions are rejected without prompting.'**
  String get newSessionDlgApprovalRequiredActionsAreRejected;

  /// No description provided for @newSessionDlgSensitiveActionsAskForConfirmation.
  ///
  /// In en, this message translates to:
  /// **'Sensitive actions ask for confirmation.'**
  String get newSessionDlgSensitiveActionsAskForConfirmation;

  /// No description provided for @newSessionDlgDeny.
  ///
  /// In en, this message translates to:
  /// **'Deny'**
  String get newSessionDlgDeny;

  /// No description provided for @newSessionDlgMoreOptions.
  ///
  /// In en, this message translates to:
  /// **'More options'**
  String get newSessionDlgMoreOptions;

  /// No description provided for @newSessionDlgExecutionMode.
  ///
  /// In en, this message translates to:
  /// **'Execution mode'**
  String get newSessionDlgExecutionMode;

  /// No description provided for @newSessionDlgSimulateWithoutModifyingFiles.
  ///
  /// In en, this message translates to:
  /// **'Simulate without modifying files'**
  String get newSessionDlgSimulateWithoutModifyingFiles;

  /// No description provided for @newSessionDlgReplayRecordedFixtures.
  ///
  /// In en, this message translates to:
  /// **'Replay recorded fixtures'**
  String get newSessionDlgReplayRecordedFixtures;

  /// No description provided for @newSessionDlgModel.
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get newSessionDlgModel;

  /// No description provided for @newSessionDlgReasoning.
  ///
  /// In en, this message translates to:
  /// **'Reasoning'**
  String get newSessionDlgReasoning;

  /// No description provided for @newSessionDlgInitialPromptOptional.
  ///
  /// In en, this message translates to:
  /// **'Initial prompt (optional)'**
  String get newSessionDlgInitialPromptOptional;

  /// No description provided for @newSessionDlgDescribeTheTaskOrStart.
  ///
  /// In en, this message translates to:
  /// **'Describe the task, or start with /skill-name…'**
  String get newSessionDlgDescribeTheTaskOrStart;

  /// No description provided for @sessionErrorCardModelResponseTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Model response timed out'**
  String get sessionErrorCardModelResponseTimedOut;

  /// No description provided for @sessionErrorCardHostConnectionLost.
  ///
  /// In en, this message translates to:
  /// **'Host connection lost'**
  String get sessionErrorCardHostConnectionLost;

  /// No description provided for @sessionErrorCardConnectionIssue.
  ///
  /// In en, this message translates to:
  /// **'Connection issue'**
  String get sessionErrorCardConnectionIssue;

  /// No description provided for @sessionErrorCardTheModelStreamStoppedResponding.
  ///
  /// In en, this message translates to:
  /// **'The model stream stopped responding. Your conversation is preserved.'**
  String get sessionErrorCardTheModelStreamStoppedResponding;

  /// No description provided for @sessionErrorCardTheDesktopAppCannotReach.
  ///
  /// In en, this message translates to:
  /// **'The desktop app cannot reach ruyi-host. Check that the host is running.'**
  String get sessionErrorCardTheDesktopAppCannotReach;

  /// No description provided for @sessionErrorCardThisRequestCouldNotFinish.
  ///
  /// In en, this message translates to:
  /// **'This request could not finish. Retry or switch models.'**
  String get sessionErrorCardThisRequestCouldNotFinish;

  /// No description provided for @sessionErrorCardTechnicalDetails.
  ///
  /// In en, this message translates to:
  /// **'Technical details'**
  String get sessionErrorCardTechnicalDetails;

  /// No description provided for @sessionErrorCardCheckHostConnection.
  ///
  /// In en, this message translates to:
  /// **'Check host connection'**
  String get sessionErrorCardCheckHostConnection;

  /// No description provided for @sessionErrorCardSwitchModel.
  ///
  /// In en, this message translates to:
  /// **'Switch model'**
  String get sessionErrorCardSwitchModel;

  /// No description provided for @sessionMarkdownExportSelectASessionFirst.
  ///
  /// In en, this message translates to:
  /// **'Select a session first'**
  String get sessionMarkdownExportSelectASessionFirst;

  /// No description provided for @sessionMarkdownExportSessionReportExportedToMark.
  ///
  /// In en, this message translates to:
  /// **'Session report exported to Markdown'**
  String get sessionMarkdownExportSessionReportExportedToMark;

  /// No description provided for @sessionOverviewPnlSkillsMcp.
  ///
  /// In en, this message translates to:
  /// **'Skills & MCP'**
  String get sessionOverviewPnlSkillsMcp;

  /// No description provided for @sessionOverviewPnlNoSkillsUsedOrMcp.
  ///
  /// In en, this message translates to:
  /// **'No skills used or MCP connected yet'**
  String get sessionOverviewPnlNoSkillsUsedOrMcp;

  /// No description provided for @sessionOverviewPnlContextUsage.
  ///
  /// In en, this message translates to:
  /// **'Context usage'**
  String get sessionOverviewPnlContextUsage;

  /// No description provided for @sessionOverviewPnlTotal.
  ///
  /// In en, this message translates to:
  /// **' · total {totalTokens}'**
  String sessionOverviewPnlTotal(String totalTokens);

  /// No description provided for @sessionOverviewPnlTurnActivity.
  ///
  /// In en, this message translates to:
  /// **'Turn activity'**
  String get sessionOverviewPnlTurnActivity;

  /// No description provided for @sessionOverviewPnlEachBarIsOneTurn.
  ///
  /// In en, this message translates to:
  /// **'Each bar is one turn; height is token usage; colors split cache read, new input, and output.'**
  String get sessionOverviewPnlEachBarIsOneTurn;

  /// No description provided for @sessionOverviewPnlTimeline.
  ///
  /// In en, this message translates to:
  /// **'Timeline'**
  String get sessionOverviewPnlTimeline;

  /// No description provided for @sessionOverviewPnlNewInput.
  ///
  /// In en, this message translates to:
  /// **'New input'**
  String get sessionOverviewPnlNewInput;

  /// No description provided for @sessionOverviewPnlTools.
  ///
  /// In en, this message translates to:
  /// **'tools'**
  String get sessionOverviewPnlTools;

  /// No description provided for @sessionOverviewPnlSkills.
  ///
  /// In en, this message translates to:
  /// **'skills'**
  String get sessionOverviewPnlSkills;

  /// No description provided for @sessionOverviewPnlTurns.
  ///
  /// In en, this message translates to:
  /// **'turns'**
  String get sessionOverviewPnlTurns;

  /// No description provided for @sessionOverviewPnlTurnTok.
  ///
  /// In en, this message translates to:
  /// **'Turn {turnIndex} · {compactTotal} tok'**
  String sessionOverviewPnlTurnTok(String turnIndex, String compactTotal);

  /// No description provided for @sessionOverviewPnlCache.
  ///
  /// In en, this message translates to:
  /// **'cache {c}'**
  String sessionOverviewPnlCache(String c);

  /// No description provided for @sessionOverviewPnlIn.
  ///
  /// In en, this message translates to:
  /// **'in {i}'**
  String sessionOverviewPnlIn(String i);

  /// No description provided for @sessionOverviewPnlOut.
  ///
  /// In en, this message translates to:
  /// **'out {o}'**
  String sessionOverviewPnlOut(String o);

  /// No description provided for @sessionOverviewPnlEffects.
  ///
  /// In en, this message translates to:
  /// **'{effectCount} effects'**
  String sessionOverviewPnlEffects(String effectCount);

  /// No description provided for @sessionOverviewPnlExecutionTrace.
  ///
  /// In en, this message translates to:
  /// **'Execution Trace'**
  String get sessionOverviewPnlExecutionTrace;

  /// No description provided for @sessionOverviewPnlNoTurnTraceRecordedYet.
  ///
  /// In en, this message translates to:
  /// **'No turn trace recorded yet.'**
  String get sessionOverviewPnlNoTurnTraceRecordedYet;

  /// No description provided for @sessionOverviewPnlCache2.
  ///
  /// In en, this message translates to:
  /// **'cache'**
  String get sessionOverviewPnlCache2;

  /// No description provided for @sbAlsoRemoveWorktree.
  ///
  /// In en, this message translates to:
  /// **'Also remove worktree'**
  String get sbAlsoRemoveWorktree;

  /// No description provided for @sbRefusedWhileItHasUncommitted.
  ///
  /// In en, this message translates to:
  /// **'Refused while it has uncommitted changes'**
  String get sbRefusedWhileItHasUncommitted;

  /// No description provided for @sbSessionTitle.
  ///
  /// In en, this message translates to:
  /// **'Session title'**
  String get sbSessionTitle;

  /// No description provided for @sbNewWorktreeSession.
  ///
  /// In en, this message translates to:
  /// **'New Worktree session…'**
  String get sbNewWorktreeSession;

  /// No description provided for @sbFiltersTheSessionListOnly.
  ///
  /// In en, this message translates to:
  /// **'Filters the session list only; press ⌘K for global search'**
  String get sbFiltersTheSessionListOnly;

  /// No description provided for @sbRunning.
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get sbRunning;

  /// No description provided for @sbUnread.
  ///
  /// In en, this message translates to:
  /// **'Unread'**
  String get sbUnread;

  /// No description provided for @sbNoRunningSessions.
  ///
  /// In en, this message translates to:
  /// **'No running sessions'**
  String get sbNoRunningSessions;

  /// No description provided for @sbNoUnreadSessions.
  ///
  /// In en, this message translates to:
  /// **'No unread sessions'**
  String get sbNoUnreadSessions;

  /// No description provided for @sbClearFilters.
  ///
  /// In en, this message translates to:
  /// **'Clear filters'**
  String get sbClearFilters;

  /// No description provided for @sbShowAll.
  ///
  /// In en, this message translates to:
  /// **'Show all'**
  String get sbShowAll;

  /// No description provided for @sbsUnpin.
  ///
  /// In en, this message translates to:
  /// **'Unpin'**
  String get sbsUnpin;

  /// No description provided for @sbsPin.
  ///
  /// In en, this message translates to:
  /// **'Pin'**
  String get sbsPin;

  /// No description provided for @tlCardItemSubagentFailed.
  ///
  /// In en, this message translates to:
  /// **'Subagent failed'**
  String get tlCardItemSubagentFailed;

  /// No description provided for @tlCardItemSubagent.
  ///
  /// In en, this message translates to:
  /// **'Subagent'**
  String get tlCardItemSubagent;

  /// No description provided for @tlCardItemSubagentTrace.
  ///
  /// In en, this message translates to:
  /// **'SUBAGENT TRACE'**
  String get tlCardItemSubagentTrace;

  /// No description provided for @tlCardItemTurnStarted.
  ///
  /// In en, this message translates to:
  /// **'Turn {arg1} started'**
  String tlCardItemTurnStarted(String arg1);

  /// No description provided for @tlCardItemContextCompacted.
  ///
  /// In en, this message translates to:
  /// **'Context compacted ({strategy})'**
  String tlCardItemContextCompacted(String strategy);

  /// No description provided for @tlCardItemContextCompacted2.
  ///
  /// In en, this message translates to:
  /// **'Context compacted'**
  String get tlCardItemContextCompacted2;

  /// No description provided for @tlCardItemCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get tlCardItemCompleted;

  /// No description provided for @tlCardItemInterrupted.
  ///
  /// In en, this message translates to:
  /// **'Interrupted'**
  String get tlCardItemInterrupted;

  /// No description provided for @tlCardItemStoppedAtBudgetLimit.
  ///
  /// In en, this message translates to:
  /// **'Stopped at budget limit'**
  String get tlCardItemStoppedAtBudgetLimit;

  /// No description provided for @tlCardItemEndedWithError.
  ///
  /// In en, this message translates to:
  /// **'Ended with error'**
  String get tlCardItemEndedWithError;

  /// No description provided for @tlCardItemBackgroundJobStarted.
  ///
  /// In en, this message translates to:
  /// **'Background job started'**
  String get tlCardItemBackgroundJobStarted;

  /// No description provided for @tlCardItemBackgroundJobExited.
  ///
  /// In en, this message translates to:
  /// **'Background job exited'**
  String get tlCardItemBackgroundJobExited;

  /// No description provided for @tlCardItemBackgroundJobFinished.
  ///
  /// In en, this message translates to:
  /// **'Background job finished'**
  String get tlCardItemBackgroundJobFinished;

  /// No description provided for @tlCardItemBackgroundJobFailedExit.
  ///
  /// In en, this message translates to:
  /// **'Background job failed (exit {exitCode})'**
  String tlCardItemBackgroundJobFailedExit(String exitCode);

  /// No description provided for @tlCardItemBackgroundJobStopped.
  ///
  /// In en, this message translates to:
  /// **'Background job stopped'**
  String get tlCardItemBackgroundJobStopped;

  /// No description provided for @tlCardItemBackgroundJobStopped2.
  ///
  /// In en, this message translates to:
  /// **'Background job stopped · {rawLabel}'**
  String tlCardItemBackgroundJobStopped2(String rawLabel);

  /// No description provided for @tlCardItemQuestionAsked.
  ///
  /// In en, this message translates to:
  /// **'Question asked'**
  String get tlCardItemQuestionAsked;

  /// No description provided for @tlCardItemQuestion.
  ///
  /// In en, this message translates to:
  /// **'Question · {preview}'**
  String tlCardItemQuestion(String preview);

  /// No description provided for @tlCardItemApprovalPolicyNeverApprovalGated.
  ///
  /// In en, this message translates to:
  /// **'Approval policy: never (approval-gated commands are rejected)'**
  String get tlCardItemApprovalPolicyNeverApprovalGated;

  /// No description provided for @tlCardItemApprovalPolicyAskBeforeRunning.
  ///
  /// In en, this message translates to:
  /// **'Approval policy: ask before running commands'**
  String get tlCardItemApprovalPolicyAskBeforeRunning;

  /// No description provided for @tlCardItemStepCheckpointContinuing.
  ///
  /// In en, this message translates to:
  /// **'Step checkpoint{stepText} · continuing'**
  String tlCardItemStepCheckpointContinuing(String stepText);

  /// No description provided for @tlCardItemNoProgress.
  ///
  /// In en, this message translates to:
  /// **'no progress'**
  String get tlCardItemNoProgress;

  /// No description provided for @tlCardItemRepeatedFailure.
  ///
  /// In en, this message translates to:
  /// **'repeated failure'**
  String get tlCardItemRepeatedFailure;

  /// No description provided for @tlCardItemLoopGuard.
  ///
  /// In en, this message translates to:
  /// **'Loop guard'**
  String get tlCardItemLoopGuard;

  /// No description provided for @tlCardItemLoopGuard2.
  ///
  /// In en, this message translates to:
  /// **'Loop guard · {guard}'**
  String tlCardItemLoopGuard2(String guard);

  /// No description provided for @tlCardItemLoopGuard3.
  ///
  /// In en, this message translates to:
  /// **'Loop guard · {guard} · {answer}'**
  String tlCardItemLoopGuard3(String guard, String answer);

  /// No description provided for @tlCardItemModelOrThinkingChanged.
  ///
  /// In en, this message translates to:
  /// **'model or thinking changed'**
  String get tlCardItemModelOrThinkingChanged;

  /// No description provided for @tlCardItemToolSchemasChanged.
  ///
  /// In en, this message translates to:
  /// **'tool schemas changed'**
  String get tlCardItemToolSchemasChanged;

  /// No description provided for @tlCardItemContextCompacted3.
  ///
  /// In en, this message translates to:
  /// **'context compacted'**
  String get tlCardItemContextCompacted3;

  /// No description provided for @tlCardItemReasoningReplayRepaired.
  ///
  /// In en, this message translates to:
  /// **'reasoning replay repaired'**
  String get tlCardItemReasoningReplayRepaired;

  /// No description provided for @tlCardItemHistoryReverted.
  ///
  /// In en, this message translates to:
  /// **'history reverted'**
  String get tlCardItemHistoryReverted;

  /// No description provided for @tlCardItemFirstRequest.
  ///
  /// In en, this message translates to:
  /// **'first request'**
  String get tlCardItemFirstRequest;

  /// No description provided for @tlCardItemNewCacheSeries.
  ///
  /// In en, this message translates to:
  /// **'New cache series'**
  String get tlCardItemNewCacheSeries;

  /// No description provided for @tlCardItemRequestPrefixChanged.
  ///
  /// In en, this message translates to:
  /// **'request prefix changed'**
  String get tlCardItemRequestPrefixChanged;

  /// No description provided for @tlCardItemRequestSeries.
  ///
  /// In en, this message translates to:
  /// **'Request series · {seriesReasonLabel}'**
  String tlCardItemRequestSeries(String seriesReasonLabel);

  /// No description provided for @tlCardItemRequestSeries2.
  ///
  /// In en, this message translates to:
  /// **'Request series'**
  String get tlCardItemRequestSeries2;

  /// No description provided for @tlCardItemFirstRequestCacheNA.
  ///
  /// In en, this message translates to:
  /// **'first request {inputTokens} · cache n/a'**
  String tlCardItemFirstRequestCacheNA(String inputTokens);

  /// No description provided for @tlCardItemHeaderChangesStartANew.
  ///
  /// In en, this message translates to:
  /// **'Header changes start a new request series. Actual prompt-cache reuse is measured from provider usage: first request {inputTokens} input, {cacheReadTokens} cached, {inputTokens2} uncached.'**
  String tlCardItemHeaderChangesStartANew(
    String inputTokens,
    String cacheReadTokens,
    String inputTokens2,
  );

  /// No description provided for @tlCardItemHeaderChangesStartANew2.
  ///
  /// In en, this message translates to:
  /// **'Header changes start a new request series. First request: {inputTokens} input; provider did not report cache usage.'**
  String tlCardItemHeaderChangesStartANew2(String inputTokens);

  /// No description provided for @tlCardItemCompactionSummary.
  ///
  /// In en, this message translates to:
  /// **'Compaction summary'**
  String get tlCardItemCompactionSummary;

  /// No description provided for @tlCardItemDenied.
  ///
  /// In en, this message translates to:
  /// **'Denied'**
  String get tlCardItemDenied;

  /// No description provided for @tlCardItemAllowed.
  ///
  /// In en, this message translates to:
  /// **'Allowed'**
  String get tlCardItemAllowed;

  /// No description provided for @tlCardItemCancelled.
  ///
  /// In en, this message translates to:
  /// **'Cancelled'**
  String get tlCardItemCancelled;

  /// No description provided for @tlCardItemPending.
  ///
  /// In en, this message translates to:
  /// **'Pending'**
  String get tlCardItemPending;

  /// No description provided for @tlCardItemArgs.
  ///
  /// In en, this message translates to:
  /// **'ARGS'**
  String get tlCardItemArgs;

  /// No description provided for @tlCardItemDeniedByApprovalPolicyThe.
  ///
  /// In en, this message translates to:
  /// **'Denied by approval policy; the command was not run.'**
  String get tlCardItemDeniedByApprovalPolicyThe;

  /// No description provided for @tlCardItemDetails.
  ///
  /// In en, this message translates to:
  /// **'Details'**
  String get tlCardItemDetails;

  /// No description provided for @tlCardItemError.
  ///
  /// In en, this message translates to:
  /// **'ERROR'**
  String get tlCardItemError;

  /// No description provided for @tlCardItemOutput.
  ///
  /// In en, this message translates to:
  /// **'OUTPUT'**
  String get tlCardItemOutput;

  /// No description provided for @tlCardItemNotFound.
  ///
  /// In en, this message translates to:
  /// **'not found'**
  String get tlCardItemNotFound;

  /// No description provided for @tlCardItemStopped.
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get tlCardItemStopped;

  /// No description provided for @tlCardItemRequestTimedOut.
  ///
  /// In en, this message translates to:
  /// **'Request timed out'**
  String get tlCardItemRequestTimedOut;

  /// No description provided for @tlCardItemApprovalBlockedThisTurn.
  ///
  /// In en, this message translates to:
  /// **'Approval blocked this turn'**
  String get tlCardItemApprovalBlockedThisTurn;

  /// No description provided for @tlCardItemVerifyFailedThisTurn.
  ///
  /// In en, this message translates to:
  /// **'Verification failed'**
  String get tlCardItemVerifyFailedThisTurn;

  /// No description provided for @tlCardItemVerifyFailedDetail.
  ///
  /// In en, this message translates to:
  /// **'Verification still failed after retries; this turn was not marked completed.'**
  String get tlCardItemVerifyFailedDetail;

  /// No description provided for @tlCardItemTurnBudgetExhausted.
  ///
  /// In en, this message translates to:
  /// **'Turn budget exhausted'**
  String get tlCardItemTurnBudgetExhausted;

  /// No description provided for @tlCardItemStepLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Step limit reached'**
  String get tlCardItemStepLimitReached;

  /// No description provided for @tlCardItemTimeLimitReached.
  ///
  /// In en, this message translates to:
  /// **'Time limit reached'**
  String get tlCardItemTimeLimitReached;

  /// No description provided for @tlCardItemNoProgressDetected.
  ///
  /// In en, this message translates to:
  /// **'No progress detected'**
  String get tlCardItemNoProgressDetected;

  /// No description provided for @tlCardItemRepeatedFailureDetected.
  ///
  /// In en, this message translates to:
  /// **'Repeated failure detected'**
  String get tlCardItemRepeatedFailureDetected;

  /// No description provided for @tlCardItemGenerationStoppedBeforeCompletion.
  ///
  /// In en, this message translates to:
  /// **'Generation stopped before completion.'**
  String get tlCardItemGenerationStoppedBeforeCompletion;

  /// No description provided for @tlCardItemTheModelTookTooLong.
  ///
  /// In en, this message translates to:
  /// **'The model took too long to respond. Try again.'**
  String get tlCardItemTheModelTookTooLong;

  /// No description provided for @tlCardItemCurrentApprovalPolicyIsAuto.
  ///
  /// In en, this message translates to:
  /// **'Current approval policy is auto-deny, so {approvalCount} approval-required action(s) were not executed. Switch to Ask and retry.'**
  String tlCardItemCurrentApprovalPolicyIsAuto(String approvalCount);

  /// No description provided for @tlCardItemActionSWereRejectedAnd.
  ///
  /// In en, this message translates to:
  /// **'{approvalCount} action(s) were rejected and not executed. Confirm permissions before retrying.'**
  String tlCardItemActionSWereRejectedAnd(String approvalCount);

  /// No description provided for @tlCardItemEffectiveTokensExceededTheTurn.
  ///
  /// In en, this message translates to:
  /// **'Effective tokens exceeded the turn budget, so execution stopped. Completed work is kept; narrow the task or send “continue” for another turn.'**
  String get tlCardItemEffectiveTokensExceededTheTurn;

  /// No description provided for @tlCardItemThisTurnReachedTheStep.
  ///
  /// In en, this message translates to:
  /// **'This turn reached the step limit and paused. Completed work is kept; send “continue” for another turn.'**
  String get tlCardItemThisTurnReachedTheStep;

  /// No description provided for @tlCardItemThisTurnReachedTheTime.
  ///
  /// In en, this message translates to:
  /// **'This turn reached the time limit and paused. Send “continue” to keep going in a new turn.'**
  String get tlCardItemThisTurnReachedTheTime;

  /// No description provided for @tlCardItemSwitchToAsk.
  ///
  /// In en, this message translates to:
  /// **'Switch to Ask'**
  String get tlCardItemSwitchToAsk;

  /// No description provided for @tlCardItemHideDetails.
  ///
  /// In en, this message translates to:
  /// **'Hide details'**
  String get tlCardItemHideDetails;

  /// No description provided for @tlCardItemPlan.
  ///
  /// In en, this message translates to:
  /// **'Plan'**
  String get tlCardItemPlan;

  /// No description provided for @tlCardItemApproveToSwitchToBuild.
  ///
  /// In en, this message translates to:
  /// **'Approve to switch to Build and continue automatically.'**
  String get tlCardItemApproveToSwitchToBuild;

  /// No description provided for @tlCardItemApproving.
  ///
  /// In en, this message translates to:
  /// **'Approving…'**
  String get tlCardItemApproving;

  /// No description provided for @tlCardItemApproveBuild.
  ///
  /// In en, this message translates to:
  /// **'Approve & build'**
  String get tlCardItemApproveBuild;

  /// No description provided for @tlCardItemPreEditSnapshot.
  ///
  /// In en, this message translates to:
  /// **'Pre-edit snapshot'**
  String get tlCardItemPreEditSnapshot;

  /// No description provided for @tlCardItemPostEditSnapshot.
  ///
  /// In en, this message translates to:
  /// **'Post-edit snapshot'**
  String get tlCardItemPostEditSnapshot;

  /// No description provided for @tlCardItemSnapshot.
  ///
  /// In en, this message translates to:
  /// **'Snapshot'**
  String get tlCardItemSnapshot;

  /// No description provided for @tlCardItemModelCall.
  ///
  /// In en, this message translates to:
  /// **'Model call'**
  String get tlCardItemModelCall;

  /// No description provided for @tlCardItemWorkspaceCheck.
  ///
  /// In en, this message translates to:
  /// **'Workspace check'**
  String get tlCardItemWorkspaceCheck;

  /// No description provided for @tlCardItemIn.
  ///
  /// In en, this message translates to:
  /// **'in {inputTokens}'**
  String tlCardItemIn(String inputTokens);

  /// No description provided for @tlCardItemOut.
  ///
  /// In en, this message translates to:
  /// **'out {outputTokens}'**
  String tlCardItemOut(String outputTokens);

  /// No description provided for @tlCardItemCache.
  ///
  /// In en, this message translates to:
  /// **'{round}% cache'**
  String tlCardItemCache(String round);

  /// No description provided for @tlListChromeGoalCompleted.
  ///
  /// In en, this message translates to:
  /// **'Goal completed'**
  String get tlListChromeGoalCompleted;

  /// No description provided for @tlListChromeGoalPaused.
  ///
  /// In en, this message translates to:
  /// **'Goal paused'**
  String get tlListChromeGoalPaused;

  /// No description provided for @tlListChromeGoalInProgress.
  ///
  /// In en, this message translates to:
  /// **'Goal in progress'**
  String get tlListChromeGoalInProgress;

  /// No description provided for @tlListChromeRounds.
  ///
  /// In en, this message translates to:
  /// **'rounds {rounds}'**
  String tlListChromeRounds(String rounds);

  /// No description provided for @tlListChromeResuming.
  ///
  /// In en, this message translates to:
  /// **'Resuming…'**
  String get tlListChromeResuming;

  /// No description provided for @tlListChromeResumeGoal.
  ///
  /// In en, this message translates to:
  /// **'Resume goal'**
  String get tlListChromeResumeGoal;

  /// No description provided for @tlListChromePausing.
  ///
  /// In en, this message translates to:
  /// **'Pausing…'**
  String get tlListChromePausing;

  /// No description provided for @tlListChromePauseGoal.
  ///
  /// In en, this message translates to:
  /// **'Pause goal'**
  String get tlListChromePauseGoal;

  /// No description provided for @tlListChromeStopping.
  ///
  /// In en, this message translates to:
  /// **'Stopping…'**
  String get tlListChromeStopping;

  /// No description provided for @tlListChromeStopGoal.
  ///
  /// In en, this message translates to:
  /// **'Stop goal'**
  String get tlListChromeStopGoal;

  /// No description provided for @tlListChromeLoadingEarlierEvents.
  ///
  /// In en, this message translates to:
  /// **'Loading earlier events…'**
  String get tlListChromeLoadingEarlierEvents;

  /// No description provided for @tlListChromeLoadEarlierEvents.
  ///
  /// In en, this message translates to:
  /// **'Load earlier events'**
  String get tlListChromeLoadEarlierEvents;

  /// No description provided for @tlMarkdownDisableLineWrap.
  ///
  /// In en, this message translates to:
  /// **'Disable line wrap'**
  String get tlMarkdownDisableLineWrap;

  /// No description provided for @tlMarkdownWrapLongLines.
  ///
  /// In en, this message translates to:
  /// **'Wrap long lines'**
  String get tlMarkdownWrapLongLines;

  /// No description provided for @tlMarkdownWrap.
  ///
  /// In en, this message translates to:
  /// **'Wrap'**
  String get tlMarkdownWrap;

  /// No description provided for @tlMarkdownShiftScrollOrDragThe.
  ///
  /// In en, this message translates to:
  /// **'Shift+scroll or drag the scrollbar to pan'**
  String get tlMarkdownShiftScrollOrDragThe;

  /// No description provided for @tlPaneExplainThisRepo.
  ///
  /// In en, this message translates to:
  /// **'Explain this repo'**
  String get tlPaneExplainThisRepo;

  /// No description provided for @tlPaneExplainTheStructureOfThis.
  ///
  /// In en, this message translates to:
  /// **'Explain the structure of this repository and its key entry points.'**
  String get tlPaneExplainTheStructureOfThis;

  /// No description provided for @tlPaneReviewUncommittedChanges.
  ///
  /// In en, this message translates to:
  /// **'Review uncommitted changes'**
  String get tlPaneReviewUncommittedChanges;

  /// No description provided for @tlPaneReviewTheUncommittedChangesIn.
  ///
  /// In en, this message translates to:
  /// **'Review the uncommitted changes in this workspace and call out risks.'**
  String get tlPaneReviewTheUncommittedChangesIn;

  /// No description provided for @tlPaneRunTestsAndDiagnose.
  ///
  /// In en, this message translates to:
  /// **'Run tests and diagnose'**
  String get tlPaneRunTestsAndDiagnose;

  /// No description provided for @tlPaneFindTheRelevantTestCommand.
  ///
  /// In en, this message translates to:
  /// **'Find the relevant test command, run it, and diagnose any failures.'**
  String get tlPaneFindTheRelevantTestCommand;

  /// No description provided for @tlPaneCommandCenter.
  ///
  /// In en, this message translates to:
  /// **'Command center'**
  String get tlPaneCommandCenter;

  /// No description provided for @tlPaneOpenWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Open workspace'**
  String get tlPaneOpenWorkspace;

  /// No description provided for @tlPaneTipRealTurnsRunIn.
  ///
  /// In en, this message translates to:
  /// **'Tip: real turns run in your workspace with shadow-git snapshots; use /dry-run to simulate or /replay to reuse recorded effects.'**
  String get tlPaneTipRealTurnsRunIn;

  /// No description provided for @tlPaneNoMessagesMatch.
  ///
  /// In en, this message translates to:
  /// **'No messages match \"{searchQuery}\"'**
  String tlPaneNoMessagesMatch(String searchQuery);

  /// No description provided for @tlPaneSearchInConversation.
  ///
  /// In en, this message translates to:
  /// **'Search in conversation…'**
  String get tlPaneSearchInConversation;

  /// No description provided for @tlPanePreviousMatch.
  ///
  /// In en, this message translates to:
  /// **'Previous match'**
  String get tlPanePreviousMatch;

  /// No description provided for @tlPaneNextMatch.
  ///
  /// In en, this message translates to:
  /// **'Next match'**
  String get tlPaneNextMatch;

  /// No description provided for @tlTailsMoreActions.
  ///
  /// In en, this message translates to:
  /// **'More actions'**
  String get tlTailsMoreActions;

  /// No description provided for @tlTailsForkHere.
  ///
  /// In en, this message translates to:
  /// **'Fork here'**
  String get tlTailsForkHere;

  /// No description provided for @tlTailsFailed.
  ///
  /// In en, this message translates to:
  /// **' · {errorsLength} failed'**
  String tlTailsFailed(String errorsLength);

  /// No description provided for @tlTailsRunning.
  ///
  /// In en, this message translates to:
  /// **'Running {step}/{count} · {active}{failSuffix}'**
  String tlTailsRunning(
    String step,
    String count,
    String active,
    String failSuffix,
  );

  /// No description provided for @tlTailsExecutedStepsFailed.
  ///
  /// In en, this message translates to:
  /// **'Executed {count} steps · {errorsLength} failed{breakdownSuffix}'**
  String tlTailsExecutedStepsFailed(
    String count,
    String errorsLength,
    String breakdownSuffix,
  );

  /// No description provided for @tlTailsExecutedSteps.
  ///
  /// In en, this message translates to:
  /// **'Executed {count} steps{breakdownSuffix}{suffix}'**
  String tlTailsExecutedSteps(
    String count,
    String breakdownSuffix,
    String suffix,
  );

  /// No description provided for @topToolbarHideAuditTrail.
  ///
  /// In en, this message translates to:
  /// **'Hide audit trail'**
  String get topToolbarHideAuditTrail;

  /// No description provided for @topToolbarShowAuditTrail.
  ///
  /// In en, this message translates to:
  /// **'Show audit trail'**
  String get topToolbarShowAuditTrail;

  /// No description provided for @trustBarCopyResponse.
  ///
  /// In en, this message translates to:
  /// **'Copy response'**
  String get trustBarCopyResponse;

  /// No description provided for @trustBarCopyTurnSummary.
  ///
  /// In en, this message translates to:
  /// **'Copy turn summary'**
  String get trustBarCopyTurnSummary;

  /// No description provided for @trustBarTurnSummaryCopied.
  ///
  /// In en, this message translates to:
  /// **'Turn summary copied'**
  String get trustBarTurnSummaryCopied;

  /// No description provided for @trustBarOpenTurnDiff.
  ///
  /// In en, this message translates to:
  /// **'Open turn diff'**
  String get trustBarOpenTurnDiff;

  /// No description provided for @trustBarRollbackToBeforeThisTurn.
  ///
  /// In en, this message translates to:
  /// **'Rollback to before this turn'**
  String get trustBarRollbackToBeforeThisTurn;

  /// No description provided for @trustBarTok.
  ///
  /// In en, this message translates to:
  /// **'{totalTokens} tok'**
  String trustBarTok(String totalTokens);

  /// No description provided for @trustBarCache.
  ///
  /// In en, this message translates to:
  /// **'Cache {round}%'**
  String trustBarCache(String round);

  /// No description provided for @trustBarCacheNA.
  ///
  /// In en, this message translates to:
  /// **'Cache n/a'**
  String get trustBarCacheNA;

  /// No description provided for @trustBarVerifyPassed.
  ///
  /// In en, this message translates to:
  /// **'Verified'**
  String get trustBarVerifyPassed;

  /// No description provided for @trustBarVerifyFailed.
  ///
  /// In en, this message translates to:
  /// **'Verify failed'**
  String get trustBarVerifyFailed;

  /// No description provided for @trustBarVerifyStale.
  ///
  /// In en, this message translates to:
  /// **'Verify stale'**
  String get trustBarVerifyStale;

  /// No description provided for @trustBarRollbackWorkspace.
  ///
  /// In en, this message translates to:
  /// **'Rollback workspace?'**
  String get trustBarRollbackWorkspace;

  /// No description provided for @trustBarThisStagesARevertOf.
  ///
  /// In en, this message translates to:
  /// **'This stages a revert of workspace files to snapshot {snapshotId}. You can review and commit or cancel the revert before it finalizes.'**
  String trustBarThisStagesARevertOf(String snapshotId);

  /// No description provided for @trustBarStageRollback.
  ///
  /// In en, this message translates to:
  /// **'Stage rollback'**
  String get trustBarStageRollback;

  /// No description provided for @trustBarThisStagesARevertTo.
  ///
  /// In en, this message translates to:
  /// **'This stages a revert to event #{seq}. You can review and commit or cancel before it finalizes.'**
  String trustBarThisStagesARevertTo(String seq);

  /// No description provided for @trustBarTurn.
  ///
  /// In en, this message translates to:
  /// **'Turn {turnIndex}'**
  String trustBarTurn(String turnIndex);

  /// No description provided for @trustBarInputOutput.
  ///
  /// In en, this message translates to:
  /// **'Input {arg1} · Output {arg2}'**
  String trustBarInputOutput(String arg1, String arg2);

  /// No description provided for @trustBarCache2.
  ///
  /// In en, this message translates to:
  /// **'Cache {arg1}%'**
  String trustBarCache2(String arg1);

  /// No description provided for @trustBarCacheNotReportedByProvider.
  ///
  /// In en, this message translates to:
  /// **'Cache not reported by provider'**
  String get trustBarCacheNotReportedByProvider;

  /// No description provided for @trustBarDurationS.
  ///
  /// In en, this message translates to:
  /// **'Duration {arg1}s'**
  String trustBarDurationS(String arg1);

  /// No description provided for @trustBarSnapshot.
  ///
  /// In en, this message translates to:
  /// **'Snapshot {snapshotId}'**
  String trustBarSnapshot(String snapshotId);

  /// No description provided for @wbBannersReal.
  ///
  /// In en, this message translates to:
  /// **'Real'**
  String get wbBannersReal;

  /// No description provided for @wbBannersExecutionModeRealAppliesChanges.
  ///
  /// In en, this message translates to:
  /// **'Execution mode: real applies changes, dry-run simulates effects, replay reuses recorded outcomes.'**
  String get wbBannersExecutionModeRealAppliesChanges;

  /// No description provided for @wbBannersReconnecting.
  ///
  /// In en, this message translates to:
  /// **'Reconnecting'**
  String get wbBannersReconnecting;

  /// No description provided for @worktreeBranchBadgeDirty.
  ///
  /// In en, this message translates to:
  /// **'{worktreeBranch} · {changedCount} dirty'**
  String worktreeBranchBadgeDirty(String worktreeBranch, String changedCount);

  /// No description provided for @worktreeBranchBadgeWorktreeBranchUncommittedChan.
  ///
  /// In en, this message translates to:
  /// **'Worktree branch: {worktreeBranch} (uncommitted changes)'**
  String worktreeBranchBadgeWorktreeBranchUncommittedChan(
    String worktreeBranch,
  );

  /// No description provided for @worktreeBranchBadgeWorktreeBranch.
  ///
  /// In en, this message translates to:
  /// **'Worktree branch: {worktreeBranch}'**
  String worktreeBranchBadgeWorktreeBranch(String worktreeBranch);

  /// No description provided for @hooksLastFailure.
  ///
  /// In en, this message translates to:
  /// **'Last failure: {eventName} · {error}'**
  String hooksLastFailure(String eventName, String error);

  /// No description provided for @settingsKernelOk.
  ///
  /// In en, this message translates to:
  /// **'ok'**
  String get settingsKernelOk;

  /// No description provided for @settingsKernelMissing.
  ///
  /// In en, this message translates to:
  /// **'missing'**
  String get settingsKernelMissing;

  /// No description provided for @settingsHealthSummary.
  ///
  /// In en, this message translates to:
  /// **'host {version} · kernel {kernelState} · {sessionsCount} sessions · {blobCount} blobs{capSuffix}'**
  String settingsHealthSummary(
    String version,
    String kernelState,
    String sessionsCount,
    String blobCount,
    String capSuffix,
  );

  /// No description provided for @cmddlgHideAuditTrail.
  ///
  /// In en, this message translates to:
  /// **'Hide audit trail'**
  String get cmddlgHideAuditTrail;

  /// No description provided for @cmddlgShowAuditTrail.
  ///
  /// In en, this message translates to:
  /// **'Show audit trail'**
  String get cmddlgShowAuditTrail;

  /// No description provided for @cmpCacheNotReported.
  ///
  /// In en, this message translates to:
  /// **'n/a'**
  String get cmpCacheNotReported;

  /// No description provided for @cmpMetricsTooltip.
  ///
  /// In en, this message translates to:
  /// **'Turns: {turnsCount} · Steps: {stepsCount} · {tpsText}\nIn: {inputTokens} · Out: {outputTokens} · Cache: {cacheReadTokens} ({cacheText})\nContext: {contextTokens} / {contextLimit} ({usagePct}%) · Cost: \${costText}'**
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
  );

  /// No description provided for @cmpctrlRemoteAuthority.
  ///
  /// In en, this message translates to:
  /// **'Remote · {authority}'**
  String cmpctrlRemoteAuthority(String authority);

  /// No description provided for @reviewTabMergeIntoBranch.
  ///
  /// In en, this message translates to:
  /// **'Merge into {branch}'**
  String reviewTabMergeIntoBranch(String branch);

  /// No description provided for @reviewTabBaseBranchFallback.
  ///
  /// In en, this message translates to:
  /// **'base'**
  String get reviewTabBaseBranchFallback;

  /// No description provided for @reviewTabCommentsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 review comment} other{{count} review comments}}'**
  String reviewTabCommentsCount(int count);

  /// No description provided for @inspTerminalRunsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 run} other{{count} runs}}'**
  String inspTerminalRunsCount(int count);

  /// No description provided for @tlCardItemStepsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 step} other{{count} steps}}'**
  String tlCardItemStepsCount(int count);

  /// No description provided for @tlCardItemToolCallsCount.
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 tool} other{{count} tools}}'**
  String tlCardItemToolCallsCount(int count);

  /// No description provided for @tlCardItemFirstRequestUncached.
  ///
  /// In en, this message translates to:
  /// **'first request {input} · uncached {uncached}'**
  String tlCardItemFirstRequestUncached(String input, String uncached);

  /// No description provided for @tlCardItemFirstRequestUncachedHit.
  ///
  /// In en, this message translates to:
  /// **'first request {input} · uncached {uncached} · {hit}% hit'**
  String tlCardItemFirstRequestUncachedHit(
    String input,
    String uncached,
    String hit,
  );

  /// No description provided for @subagentCreateTitle.
  ///
  /// In en, this message translates to:
  /// **'New subagent'**
  String get subagentCreateTitle;

  /// No description provided for @subagentEditTitle.
  ///
  /// In en, this message translates to:
  /// **'Edit subagent'**
  String get subagentEditTitle;

  /// No description provided for @subagentDeleteTitle.
  ///
  /// In en, this message translates to:
  /// **'Delete subagent?'**
  String get subagentDeleteTitle;

  /// No description provided for @subagentDeleteConfirm.
  ///
  /// In en, this message translates to:
  /// **'This removes user subagent {name} from ~/.ruyi/subagents. Workspace files are not affected.'**
  String subagentDeleteConfirm(String name);

  /// No description provided for @subagentSaved.
  ///
  /// In en, this message translates to:
  /// **'Subagent saved'**
  String get subagentSaved;

  /// No description provided for @subagentDeleted.
  ///
  /// In en, this message translates to:
  /// **'Subagent deleted'**
  String get subagentDeleted;

  /// No description provided for @subagentWorkspaceReadOnly.
  ///
  /// In en, this message translates to:
  /// **'Workspace manifest (read-only)'**
  String get subagentWorkspaceReadOnly;

  /// No description provided for @subagentManageHint.
  ///
  /// In en, this message translates to:
  /// **'User manifests in ~/.ruyi/subagents can be created, edited and deleted here. Workspace .ruyi/subagents entries are read-only.'**
  String get subagentManageHint;

  /// No description provided for @subagentSystemPromptLabel.
  ///
  /// In en, this message translates to:
  /// **'System prompt'**
  String get subagentSystemPromptLabel;

  /// No description provided for @subagentSystemPromptRequired.
  ///
  /// In en, this message translates to:
  /// **'System prompt must not be empty'**
  String get subagentSystemPromptRequired;

  /// No description provided for @subagentAllowedTools.
  ///
  /// In en, this message translates to:
  /// **'Allowed tools'**
  String get subagentAllowedTools;

  /// No description provided for @subagentReadonlyLabel.
  ///
  /// In en, this message translates to:
  /// **'Read-only (only read, lsp, question tools)'**
  String get subagentReadonlyLabel;

  /// No description provided for @subagentMaxStepsLabel.
  ///
  /// In en, this message translates to:
  /// **'maxSteps (0–64)'**
  String get subagentMaxStepsLabel;

  /// No description provided for @subagentMaxStepsHardHint.
  ///
  /// In en, this message translates to:
  /// **'0 = default steps; hard max 64'**
  String get subagentMaxStepsHardHint;

  /// No description provided for @subagentMaxStepsInvalid.
  ///
  /// In en, this message translates to:
  /// **'maxSteps must be an integer between 0 and 64'**
  String get subagentMaxStepsInvalid;

  /// No description provided for @subagentReadonlyToolsError.
  ///
  /// In en, this message translates to:
  /// **'Read-only subagents can only allow read, lsp, and question tools'**
  String get subagentReadonlyToolsError;

  /// No description provided for @teamsTitle.
  ///
  /// In en, this message translates to:
  /// **'Teams'**
  String get teamsTitle;

  /// No description provided for @teamsNewTeam.
  ///
  /// In en, this message translates to:
  /// **'New Team'**
  String get teamsNewTeam;

  /// No description provided for @teamsEmptyTitle.
  ///
  /// In en, this message translates to:
  /// **'No teams yet'**
  String get teamsEmptyTitle;

  /// No description provided for @teamsEmptyHint.
  ///
  /// In en, this message translates to:
  /// **'Create a team to coordinate sessions, tasks, and messages.'**
  String get teamsEmptyHint;

  /// No description provided for @teamsSelectHint.
  ///
  /// In en, this message translates to:
  /// **'Select a team to view tasks, messages, and members.'**
  String get teamsSelectHint;

  /// No description provided for @teamsLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load teams'**
  String get teamsLoadFailed;

  /// No description provided for @teamsDetailLoadFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed to load team details'**
  String get teamsDetailLoadFailed;

  /// No description provided for @teamsActionFailed.
  ///
  /// In en, this message translates to:
  /// **'Team action failed: {error}'**
  String teamsActionFailed(String error);

  /// No description provided for @teamsToggleAutoRefresh.
  ///
  /// In en, this message translates to:
  /// **'Toggle automatic refresh'**
  String get teamsToggleAutoRefresh;

  /// No description provided for @teamsTabTasks.
  ///
  /// In en, this message translates to:
  /// **'Tasks'**
  String get teamsTabTasks;

  /// No description provided for @teamsTabMessages.
  ///
  /// In en, this message translates to:
  /// **'Messages'**
  String get teamsTabMessages;

  /// No description provided for @teamsTabMembers.
  ///
  /// In en, this message translates to:
  /// **'Members'**
  String get teamsTabMembers;

  /// No description provided for @teamsFilterAll.
  ///
  /// In en, this message translates to:
  /// **'All'**
  String get teamsFilterAll;

  /// No description provided for @teamsStatusOpen.
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get teamsStatusOpen;

  /// No description provided for @teamsStatusClaimed.
  ///
  /// In en, this message translates to:
  /// **'Claimed'**
  String get teamsStatusClaimed;

  /// No description provided for @teamsStatusCompleted.
  ///
  /// In en, this message translates to:
  /// **'Completed'**
  String get teamsStatusCompleted;

  /// No description provided for @teamsStatusFailed.
  ///
  /// In en, this message translates to:
  /// **'Failed'**
  String get teamsStatusFailed;

  /// No description provided for @teamsNewTask.
  ///
  /// In en, this message translates to:
  /// **'New Task'**
  String get teamsNewTask;

  /// No description provided for @teamsTaskTitleLabel.
  ///
  /// In en, this message translates to:
  /// **'Task title'**
  String get teamsTaskTitleLabel;

  /// No description provided for @teamsDescriptionLabel.
  ///
  /// In en, this message translates to:
  /// **'Description (optional)'**
  String get teamsDescriptionLabel;

  /// No description provided for @teamsTaskTitleRequired.
  ///
  /// In en, this message translates to:
  /// **'Title must not be empty'**
  String get teamsTaskTitleRequired;

  /// No description provided for @teamsCreatorLabel.
  ///
  /// In en, this message translates to:
  /// **'Creator session'**
  String get teamsCreatorLabel;

  /// No description provided for @teamsEmptyTasks.
  ///
  /// In en, this message translates to:
  /// **'No tasks match this filter'**
  String get teamsEmptyTasks;

  /// No description provided for @teamsClaimAction.
  ///
  /// In en, this message translates to:
  /// **'Claim'**
  String get teamsClaimAction;

  /// No description provided for @teamsClaimSessionLabel.
  ///
  /// In en, this message translates to:
  /// **'Claim with session'**
  String get teamsClaimSessionLabel;

  /// No description provided for @teamsCompleteAction.
  ///
  /// In en, this message translates to:
  /// **'Complete'**
  String get teamsCompleteAction;

  /// No description provided for @teamsFailAction.
  ///
  /// In en, this message translates to:
  /// **'Mark Failed'**
  String get teamsFailAction;

  /// No description provided for @teamsSummaryLabel.
  ///
  /// In en, this message translates to:
  /// **'Summary (optional)'**
  String get teamsSummaryLabel;

  /// No description provided for @teamsFailReasonLabel.
  ///
  /// In en, this message translates to:
  /// **'Failure reason (optional)'**
  String get teamsFailReasonLabel;

  /// No description provided for @teamsOwnerLabel.
  ///
  /// In en, this message translates to:
  /// **'Owner: {sessionId}'**
  String teamsOwnerLabel(String sessionId);

  /// No description provided for @teamsBroadcast.
  ///
  /// In en, this message translates to:
  /// **'Broadcast'**
  String get teamsBroadcast;

  /// No description provided for @teamsMessageHint.
  ///
  /// In en, this message translates to:
  /// **'Write a message…'**
  String get teamsMessageHint;

  /// No description provided for @teamsSendAction.
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get teamsSendAction;

  /// No description provided for @teamsEmptyMessages.
  ///
  /// In en, this message translates to:
  /// **'No messages yet'**
  String get teamsEmptyMessages;

  /// No description provided for @teamsFromLabel.
  ///
  /// In en, this message translates to:
  /// **'From'**
  String get teamsFromLabel;

  /// No description provided for @teamsToLabel.
  ///
  /// In en, this message translates to:
  /// **'To'**
  String get teamsToLabel;

  /// No description provided for @teamsAddMember.
  ///
  /// In en, this message translates to:
  /// **'Add Member'**
  String get teamsAddMember;

  /// No description provided for @teamsSessionIdLabel.
  ///
  /// In en, this message translates to:
  /// **'Session ID'**
  String get teamsSessionIdLabel;

  /// No description provided for @teamsRoleLabel.
  ///
  /// In en, this message translates to:
  /// **'Role'**
  String get teamsRoleLabel;

  /// No description provided for @teamsSessionIdRequired.
  ///
  /// In en, this message translates to:
  /// **'Session ID must not be empty'**
  String get teamsSessionIdRequired;

  /// No description provided for @teamsMemberAlreadyExists.
  ///
  /// In en, this message translates to:
  /// **'This session is already a team member'**
  String get teamsMemberAlreadyExists;

  /// No description provided for @teamsEmptyMembers.
  ///
  /// In en, this message translates to:
  /// **'No members yet'**
  String get teamsEmptyMembers;

  /// No description provided for @teamsMemberCount.
  ///
  /// In en, this message translates to:
  /// **'{count} members'**
  String teamsMemberCount(int count);

  /// No description provided for @teamsTeamNameLabel.
  ///
  /// In en, this message translates to:
  /// **'Team name'**
  String get teamsTeamNameLabel;

  /// No description provided for @teamsTeamNameRequired.
  ///
  /// In en, this message translates to:
  /// **'Team name must not be empty'**
  String get teamsTeamNameRequired;

  /// No description provided for @teamsOwnerSessionLabel.
  ///
  /// In en, this message translates to:
  /// **'Owner session'**
  String get teamsOwnerSessionLabel;

  /// No description provided for @planExitApprovalTitle.
  ///
  /// In en, this message translates to:
  /// **'Approve plan and start building'**
  String get planExitApprovalTitle;

  /// No description provided for @planApprovedNotice.
  ///
  /// In en, this message translates to:
  /// **'Plan approved · switched to build'**
  String get planApprovedNotice;

  /// No description provided for @reviewTabRevertHunk.
  ///
  /// In en, this message translates to:
  /// **'Revert hunk'**
  String get reviewTabRevertHunk;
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
