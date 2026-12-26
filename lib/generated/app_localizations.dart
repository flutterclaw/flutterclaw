import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:material_ui/material_ui.dart' show GlobalMaterialLocalizations;
import 'package:intl/intl.dart' as intl;

import 'app_localizations_ar.dart';
import 'app_localizations_cs.dart';
import 'app_localizations_de.dart';
import 'app_localizations_en.dart';
import 'app_localizations_es.dart';
import 'app_localizations_fr.dart';
import 'app_localizations_hi.dart';
import 'app_localizations_id.dart';
import 'app_localizations_it.dart';
import 'app_localizations_ja.dart';
import 'app_localizations_ko.dart';
import 'app_localizations_nl.dart';
import 'app_localizations_pl.dart';
import 'app_localizations_pt.dart';
import 'app_localizations_ru.dart';
import 'app_localizations_th.dart';
import 'app_localizations_tr.dart';
import 'app_localizations_uk.dart';
import 'app_localizations_vi.dart';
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
/// import 'generated/app_localizations.dart';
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
    Locale('ar'),
    Locale('cs'),
    Locale('de'),
    Locale('en'),
    Locale('es'),
    Locale('fr'),
    Locale('hi'),
    Locale('id'),
    Locale('it'),
    Locale('ja'),
    Locale('ko'),
    Locale('nl'),
    Locale('pl'),
    Locale('pt'),
    Locale('ru'),
    Locale('th'),
    Locale('tr'),
    Locale('uk'),
    Locale('vi'),
    Locale('zh'),
  ];

  /// Application title
  ///
  /// In en, this message translates to:
  /// **'FlutterClaw'**
  String get appTitle;

  /// Chat tab label
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get chat;

  /// Channels tab label
  ///
  /// In en, this message translates to:
  /// **'Channels'**
  String get channels;

  /// Agent tab label
  ///
  /// In en, this message translates to:
  /// **'Agent'**
  String get agent;

  /// Settings tab label
  ///
  /// In en, this message translates to:
  /// **'Settings'**
  String get settings;

  /// Welcome page button
  ///
  /// In en, this message translates to:
  /// **'Get Started'**
  String get getStarted;

  /// App tagline
  ///
  /// In en, this message translates to:
  /// **'Your personal AI assistant'**
  String get yourPersonalAssistant;

  /// Feature description
  ///
  /// In en, this message translates to:
  /// **'Multi-channel chat'**
  String get multiChannelChat;

  /// Multi-channel chat description
  ///
  /// In en, this message translates to:
  /// **'Telegram, Discord, Chat and more'**
  String get multiChannelChatDesc;

  /// Feature description
  ///
  /// In en, this message translates to:
  /// **'Powerful AI models'**
  String get powerfulAIModels;

  /// AI models description
  ///
  /// In en, this message translates to:
  /// **'OpenAI, Anthropic, Grok, and free models'**
  String get powerfulAIModelsDesc;

  /// Feature description
  ///
  /// In en, this message translates to:
  /// **'Local gateway'**
  String get localGateway;

  /// Local gateway description
  ///
  /// In en, this message translates to:
  /// **'Runs on your device, your data stays yours'**
  String get localGatewayDesc;

  /// Provider selection page title
  ///
  /// In en, this message translates to:
  /// **'Choose a Provider'**
  String get chooseProvider;

  /// Provider selection description
  ///
  /// In en, this message translates to:
  /// **'Select how you want to connect to AI models.'**
  String get selectProviderDesc;

  /// Free providers section title
  ///
  /// In en, this message translates to:
  /// **'Start for Free'**
  String get startForFree;

  /// Free providers description
  ///
  /// In en, this message translates to:
  /// **'These providers offer free models to get you started with no cost.'**
  String get freeProvidersDesc;

  /// Free badge label
  ///
  /// In en, this message translates to:
  /// **'FREE'**
  String get free;

  /// Paid providers section title
  ///
  /// In en, this message translates to:
  /// **'Other Providers'**
  String get otherProviders;

  /// Auth page title
  ///
  /// In en, this message translates to:
  /// **'Connect to {provider}'**
  String connectToProvider(String provider);

  /// Auth page description
  ///
  /// In en, this message translates to:
  /// **'Enter your API key and select a model.'**
  String get enterApiKeyDesc;

  /// API key prompt
  ///
  /// In en, this message translates to:
  /// **'Don\'t have an API key?'**
  String get dontHaveApiKey;

  /// API key instructions
  ///
  /// In en, this message translates to:
  /// **'Create an account and copy your key.'**
  String get createAccountCopyKey;

  /// Sign up button
  ///
  /// In en, this message translates to:
  /// **'Sign up'**
  String get signUp;

  /// API key field label
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get apiKey;

  /// Paste button tooltip
  ///
  /// In en, this message translates to:
  /// **'Paste from clipboard'**
  String get pasteFromClipboard;

  /// API base URL field label
  ///
  /// In en, this message translates to:
  /// **'API Base URL'**
  String get apiBaseUrl;

  /// Model selection label
  ///
  /// In en, this message translates to:
  /// **'Select Model'**
  String get selectModel;

  /// Model ID field label
  ///
  /// In en, this message translates to:
  /// **'Model ID'**
  String get modelId;

  /// Validate button label
  ///
  /// In en, this message translates to:
  /// **'Validate Key'**
  String get validateKey;

  /// Progress label while validating credentials
  ///
  /// In en, this message translates to:
  /// **'Validating...'**
  String get validating;

  /// Invalid key error
  ///
  /// In en, this message translates to:
  /// **'Invalid API key'**
  String get invalidApiKey;

  /// Gateway page title
  ///
  /// In en, this message translates to:
  /// **'Gateway Configuration'**
  String get gatewayConfiguration;

  /// Gateway configuration description
  ///
  /// In en, this message translates to:
  /// **'The gateway is the local control plane for your assistant.'**
  String get gatewayConfigDesc;

  /// Gateway settings note
  ///
  /// In en, this message translates to:
  /// **'The default settings work for most users. Only change these if you know what you need.'**
  String get defaultSettingsNote;

  /// Host field label
  ///
  /// In en, this message translates to:
  /// **'Host'**
  String get host;

  /// Port field label
  ///
  /// In en, this message translates to:
  /// **'Port'**
  String get port;

  /// Auto-start toggle label
  ///
  /// In en, this message translates to:
  /// **'Auto-start gateway'**
  String get autoStartGateway;

  /// Auto-start description
  ///
  /// In en, this message translates to:
  /// **'Start the gateway automatically when the app launches.'**
  String get autoStartGatewayDesc;

  /// Channels page title
  ///
  /// In en, this message translates to:
  /// **'Channels'**
  String get channelsPageTitle;

  /// Channels page description
  ///
  /// In en, this message translates to:
  /// **'Optionally connect messaging channels. You can always set these up later in Settings.'**
  String get channelsPageDesc;

  /// Telegram channel name
  ///
  /// In en, this message translates to:
  /// **'Telegram'**
  String get telegram;

  /// Telegram description
  ///
  /// In en, this message translates to:
  /// **'Connect a Telegram bot.'**
  String get connectTelegramBot;

  /// BotFather link label
  ///
  /// In en, this message translates to:
  /// **'Open BotFather'**
  String get openBotFather;

  /// Discord channel name
  ///
  /// In en, this message translates to:
  /// **'Discord'**
  String get discord;

  /// Discord description
  ///
  /// In en, this message translates to:
  /// **'Connect a Discord bot.'**
  String get connectDiscordBot;

  /// Discord developer portal link
  ///
  /// In en, this message translates to:
  /// **'Developer Portal'**
  String get developerPortal;

  /// Bot token field label
  ///
  /// In en, this message translates to:
  /// **'Bot Token'**
  String get botToken;

  /// Platform-specific bot token
  ///
  /// In en, this message translates to:
  /// **'{platform} Bot Token'**
  String telegramBotToken(String platform);

  /// Completion page title
  ///
  /// In en, this message translates to:
  /// **'Ready to Go'**
  String get readyToGo;

  /// Completion page description
  ///
  /// In en, this message translates to:
  /// **'Review your configuration and start FlutterClaw.'**
  String get reviewConfiguration;

  /// Model section label
  ///
  /// In en, this message translates to:
  /// **'Model'**
  String get model;

  /// Provider attribution
  ///
  /// In en, this message translates to:
  /// **'via {provider}'**
  String viaProvider(String provider);

  /// Gateway section label
  ///
  /// In en, this message translates to:
  /// **'Gateway'**
  String get gateway;

  /// Default channels message
  ///
  /// In en, this message translates to:
  /// **'Chat only (you can add more later)'**
  String get webChatOnly;

  /// In-app chat channel name
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get webChat;

  /// Starting status
  ///
  /// In en, this message translates to:
  /// **'Starting...'**
  String get starting;

  /// Start button label
  ///
  /// In en, this message translates to:
  /// **'Start FlutterClaw'**
  String get startFlutterClaw;

  /// New session tooltip
  ///
  /// In en, this message translates to:
  /// **'New session'**
  String get newSession;

  /// Photo library option
  ///
  /// In en, this message translates to:
  /// **'Photo Library'**
  String get photoLibrary;

  /// Camera option
  ///
  /// In en, this message translates to:
  /// **'Camera'**
  String get camera;

  /// Default image caption
  ///
  /// In en, this message translates to:
  /// **'What do you see in this image?'**
  String get whatDoYouSeeInImage;

  /// Simulator error
  ///
  /// In en, this message translates to:
  /// **'Image picker not available on Simulator. Use a real device.'**
  String get imagePickerNotAvailable;

  /// Image picker error
  ///
  /// In en, this message translates to:
  /// **'Could not open image picker.'**
  String get couldNotOpenImagePicker;

  /// Copy confirmation
  ///
  /// In en, this message translates to:
  /// **'Copied to clipboard'**
  String get copiedToClipboard;

  /// Attach button tooltip
  ///
  /// In en, this message translates to:
  /// **'Attach image'**
  String get attachImage;

  /// Chat input placeholder
  ///
  /// In en, this message translates to:
  /// **'Message FlutterClaw...'**
  String get messageFlutterClaw;

  /// Channels screen title
  ///
  /// In en, this message translates to:
  /// **'Channels & Gateway'**
  String get channelsAndGateway;

  /// Stop button
  ///
  /// In en, this message translates to:
  /// **'Stop'**
  String get stop;

  /// Start button
  ///
  /// In en, this message translates to:
  /// **'Start'**
  String get start;

  /// Status label
  ///
  /// In en, this message translates to:
  /// **'Status: {status}'**
  String status(String status);

  /// WebChat description
  ///
  /// In en, this message translates to:
  /// **'Built-in chat interface'**
  String get builtInChatInterface;

  /// Channel status
  ///
  /// In en, this message translates to:
  /// **'Not configured'**
  String get notConfigured;

  /// Channel status
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connected;

  /// Channel status
  ///
  /// In en, this message translates to:
  /// **'Configured (starting...)'**
  String get configuredStarting;

  /// Telegram config dialog title
  ///
  /// In en, this message translates to:
  /// **'Telegram Configuration'**
  String get telegramConfiguration;

  /// Telegram token hint
  ///
  /// In en, this message translates to:
  /// **'From @BotFather'**
  String get fromBotFather;

  /// Allowed users field label
  ///
  /// In en, this message translates to:
  /// **'Allowed User IDs (comma separated)'**
  String get allowedUserIds;

  /// Allow all users hint
  ///
  /// In en, this message translates to:
  /// **'Leave empty to allow all'**
  String get leaveEmptyToAllowAll;

  /// Cancel button
  ///
  /// In en, this message translates to:
  /// **'Cancel'**
  String get cancel;

  /// Save and connect button
  ///
  /// In en, this message translates to:
  /// **'Save & Connect'**
  String get saveAndConnect;

  /// Discord config dialog title
  ///
  /// In en, this message translates to:
  /// **'Discord Configuration'**
  String get discordConfiguration;

  /// Pairing section title
  ///
  /// In en, this message translates to:
  /// **'Pending Pairing Requests'**
  String get pendingPairingRequests;

  /// Approve button tooltip
  ///
  /// In en, this message translates to:
  /// **'Approve'**
  String get approve;

  /// Reject button tooltip
  ///
  /// In en, this message translates to:
  /// **'Reject'**
  String get reject;

  /// Expired status
  ///
  /// In en, this message translates to:
  /// **'Expired'**
  String get expired;

  /// Time remaining
  ///
  /// In en, this message translates to:
  /// **'{minutes}m left'**
  String minutesLeft(int minutes);

  /// Workspace section title
  ///
  /// In en, this message translates to:
  /// **'Workspace Files'**
  String get workspaceFiles;

  /// Agent subtitle
  ///
  /// In en, this message translates to:
  /// **'Personal AI Assistant'**
  String get personalAIAssistant;

  /// Sessions section title
  ///
  /// In en, this message translates to:
  /// **'Sessions ({count})'**
  String sessionsCount(int count);

  /// Empty sessions message
  ///
  /// In en, this message translates to:
  /// **'No active sessions'**
  String get noActiveSessions;

  /// Empty sessions hint
  ///
  /// In en, this message translates to:
  /// **'Start a conversation to create one'**
  String get startConversationToCreate;

  /// Empty sessions hint (alternative)
  ///
  /// In en, this message translates to:
  /// **'Start a conversation to see sessions here'**
  String get startConversationToSee;

  /// Reset action
  ///
  /// In en, this message translates to:
  /// **'Reset'**
  String get reset;

  /// Cron jobs section title
  ///
  /// In en, this message translates to:
  /// **'Cron Jobs'**
  String get cronJobs;

  /// Empty cron jobs message
  ///
  /// In en, this message translates to:
  /// **'No cron jobs'**
  String get noCronJobs;

  /// Cron jobs hint
  ///
  /// In en, this message translates to:
  /// **'Add scheduled tasks for your agent'**
  String get addScheduledTasks;

  /// Run job action
  ///
  /// In en, this message translates to:
  /// **'Run Now'**
  String get runNow;

  /// Enable action
  ///
  /// In en, this message translates to:
  /// **'Enable'**
  String get enable;

  /// Disable action
  ///
  /// In en, this message translates to:
  /// **'Disable'**
  String get disable;

  /// Delete action
  ///
  /// In en, this message translates to:
  /// **'Delete'**
  String get delete;

  /// Skills section title
  ///
  /// In en, this message translates to:
  /// **'Skills'**
  String get skills;

  /// ClawHub button tooltip
  ///
  /// In en, this message translates to:
  /// **'Browse ClawHub'**
  String get browseClawHub;

  /// Empty skills message
  ///
  /// In en, this message translates to:
  /// **'No skills installed'**
  String get noSkillsInstalled;

  /// Skills hint
  ///
  /// In en, this message translates to:
  /// **'Browse ClawHub to add skills'**
  String get browseClawHubToAdd;

  /// Remove skill confirmation
  ///
  /// In en, this message translates to:
  /// **'Remove \"{name}\" from your skills?'**
  String removeSkillConfirm(String name);

  /// ClawHub browser title
  ///
  /// In en, this message translates to:
  /// **'ClawHub Skills'**
  String get clawHubSkills;

  /// Search field hint
  ///
  /// In en, this message translates to:
  /// **'Search skills...'**
  String get searchSkills;

  /// No results message
  ///
  /// In en, this message translates to:
  /// **'No skills found. Try a different search.'**
  String get noSkillsFound;

  /// Install success message
  ///
  /// In en, this message translates to:
  /// **'Installed {name}'**
  String installedSkill(String name);

  /// Install failure message
  ///
  /// In en, this message translates to:
  /// **'Failed to install {name}'**
  String failedToInstallSkill(String name);

  /// Add cron job dialog title
  ///
  /// In en, this message translates to:
  /// **'Add Cron Job'**
  String get addCronJob;

  /// Job name field label
  ///
  /// In en, this message translates to:
  /// **'Job Name'**
  String get jobName;

  /// Job name example
  ///
  /// In en, this message translates to:
  /// **'e.g. Daily Summary'**
  String get dailySummaryExample;

  /// Task prompt field label
  ///
  /// In en, this message translates to:
  /// **'Task Prompt'**
  String get taskPrompt;

  /// Task prompt hint
  ///
  /// In en, this message translates to:
  /// **'What should the agent do?'**
  String get whatShouldAgentDo;

  /// Interval field label
  ///
  /// In en, this message translates to:
  /// **'Interval'**
  String get interval;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every 5 minutes'**
  String get every5Minutes;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every 15 minutes'**
  String get every15Minutes;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every 30 minutes'**
  String get every30Minutes;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every hour'**
  String get everyHour;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every 6 hours'**
  String get every6Hours;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every 12 hours'**
  String get every12Hours;

  /// Interval option
  ///
  /// In en, this message translates to:
  /// **'Every 24 hours'**
  String get every24Hours;

  /// Add button
  ///
  /// In en, this message translates to:
  /// **'Add'**
  String get add;

  /// Save button
  ///
  /// In en, this message translates to:
  /// **'Save'**
  String get save;

  /// Sessions screen title
  ///
  /// In en, this message translates to:
  /// **'Sessions'**
  String get sessions;

  /// Message count
  ///
  /// In en, this message translates to:
  /// **'{count} messages'**
  String messagesCount(int count);

  /// Token count
  ///
  /// In en, this message translates to:
  /// **'{count} tokens'**
  String tokensCount(int count);

  /// Compact action
  ///
  /// In en, this message translates to:
  /// **'Compact'**
  String get compact;

  /// Models section title
  ///
  /// In en, this message translates to:
  /// **'Models'**
  String get models;

  /// Empty models message
  ///
  /// In en, this message translates to:
  /// **'No models configured'**
  String get noModelsConfigured;

  /// Models hint
  ///
  /// In en, this message translates to:
  /// **'Add a model to start chatting'**
  String get addModelToStartChatting;

  /// Add model button
  ///
  /// In en, this message translates to:
  /// **'Add Model'**
  String get addModel;

  /// Default badge
  ///
  /// In en, this message translates to:
  /// **'DEFAULT'**
  String get default_;

  /// Auto-start label
  ///
  /// In en, this message translates to:
  /// **'Auto-start'**
  String get autoStart;

  /// Auto-start description
  ///
  /// In en, this message translates to:
  /// **'Start gateway when app launches'**
  String get startGatewayWhenLaunches;

  /// Heartbeat section title
  ///
  /// In en, this message translates to:
  /// **'Heartbeat'**
  String get heartbeat;

  /// Enabled toggle
  ///
  /// In en, this message translates to:
  /// **'Enabled'**
  String get enabled;

  /// Heartbeat description
  ///
  /// In en, this message translates to:
  /// **'Periodic agent tasks from HEARTBEAT.md'**
  String get periodicAgentTasks;

  /// Interval display
  ///
  /// In en, this message translates to:
  /// **'{minutes} min'**
  String intervalMinutes(int minutes);

  /// About section title
  ///
  /// In en, this message translates to:
  /// **'About'**
  String get about;

  /// App description
  ///
  /// In en, this message translates to:
  /// **'Personal AI Assistant for iOS & Android'**
  String get personalAIAssistantForIOS;

  /// Version label
  ///
  /// In en, this message translates to:
  /// **'Version'**
  String get version;

  /// Attribution
  ///
  /// In en, this message translates to:
  /// **'Based on OpenClaw'**
  String get basedOnOpenClaw;

  /// Remove model dialog title
  ///
  /// In en, this message translates to:
  /// **'Remove model?'**
  String get removeModel;

  /// Remove model confirmation
  ///
  /// In en, this message translates to:
  /// **'Remove \"{name}\" from your models?'**
  String removeModelConfirm(String name);

  /// Remove button
  ///
  /// In en, this message translates to:
  /// **'Remove'**
  String get remove;

  /// Set as default button
  ///
  /// In en, this message translates to:
  /// **'Set as Default'**
  String get setAsDefault;

  /// Paste tooltip
  ///
  /// In en, this message translates to:
  /// **'Paste'**
  String get paste;

  /// Step 1 label
  ///
  /// In en, this message translates to:
  /// **'1. Choose Provider'**
  String get chooseProviderStep;

  /// Step 2 label
  ///
  /// In en, this message translates to:
  /// **'2. Select Model'**
  String get selectModelStep;

  /// Step 3 label
  ///
  /// In en, this message translates to:
  /// **'3. API Key'**
  String get apiKeyStep;

  /// API key link text
  ///
  /// In en, this message translates to:
  /// **'Get API key at {provider}'**
  String getApiKeyAt(String provider);

  /// Time ago format
  ///
  /// In en, this message translates to:
  /// **'just now'**
  String get justNow;

  /// Time ago format
  ///
  /// In en, this message translates to:
  /// **'{minutes}m ago'**
  String minutesAgo(int minutes);

  /// Time ago format
  ///
  /// In en, this message translates to:
  /// **'{hours}h ago'**
  String hoursAgo(int hours);

  /// Time ago format
  ///
  /// In en, this message translates to:
  /// **'{days}d ago'**
  String daysAgo(int days);

  /// Microphone permission error
  ///
  /// In en, this message translates to:
  /// **'Microphone permission denied'**
  String get microphonePermissionDenied;

  /// Transcription unavailable error
  ///
  /// In en, this message translates to:
  /// **'Live transcription unavailable: {error}'**
  String liveTranscriptionUnavailable(String error);

  /// Recording start error
  ///
  /// In en, this message translates to:
  /// **'Failed to start recording: {error}'**
  String failedToStartRecording(String error);

  /// Transcription method message
  ///
  /// In en, this message translates to:
  /// **'Using on-device transcription'**
  String get usingOnDeviceTranscription;

  /// Whisper transcription status
  ///
  /// In en, this message translates to:
  /// **'Transcribing with Whisper API...'**
  String get transcribingWithWhisper;

  /// Whisper API error
  ///
  /// In en, this message translates to:
  /// **'Whisper API failed: {error}'**
  String whisperApiFailed(String error);

  /// No transcription message
  ///
  /// In en, this message translates to:
  /// **'No transcription captured'**
  String get noTranscriptionCaptured;

  /// Recording stop error
  ///
  /// In en, this message translates to:
  /// **'Failed to stop recording: {error}'**
  String failedToStopRecording(String error);

  /// Pause/resume error
  ///
  /// In en, this message translates to:
  /// **'Failed to {action}: {error}'**
  String failedToPauseResume(String action, String error);

  /// Pause tooltip
  ///
  /// In en, this message translates to:
  /// **'Pause'**
  String get pause;

  /// Resume tooltip
  ///
  /// In en, this message translates to:
  /// **'Resume'**
  String get resume;

  /// Send tooltip
  ///
  /// In en, this message translates to:
  /// **'Send'**
  String get send;

  /// Live Activity status message
  ///
  /// In en, this message translates to:
  /// **'Live Activity active'**
  String get liveActivityActive;

  /// Restart gateway tooltip
  ///
  /// In en, this message translates to:
  /// **'Restart Gateway'**
  String get restartGateway;

  /// Current model display
  ///
  /// In en, this message translates to:
  /// **'Model: {model}'**
  String modelLabel(String model);

  /// Gateway uptime display
  ///
  /// In en, this message translates to:
  /// **'Uptime: {uptime}'**
  String uptimeLabel(String uptime);

  /// iOS background mode message
  ///
  /// In en, this message translates to:
  /// **'iOS: Background support enabled - gateway can continue responding'**
  String get iosBackgroundSupportActive;

  /// WebChat description
  ///
  /// In en, this message translates to:
  /// **'Built-in chat interface'**
  String get webChatBuiltIn;

  /// Configure button
  ///
  /// In en, this message translates to:
  /// **'Configure'**
  String get configure;

  /// Disconnect button
  ///
  /// In en, this message translates to:
  /// **'Disconnect'**
  String get disconnect;

  /// Agents tab label
  ///
  /// In en, this message translates to:
  /// **'Agents'**
  String get agents;

  /// Agent files tab label
  ///
  /// In en, this message translates to:
  /// **'Agent Files'**
  String get agentFiles;

  /// Create agent button
  ///
  /// In en, this message translates to:
  /// **'Create Agent'**
  String get createAgent;

  /// Edit agent button
  ///
  /// In en, this message translates to:
  /// **'Edit Agent'**
  String get editAgent;

  /// Empty state message
  ///
  /// In en, this message translates to:
  /// **'No agents yet'**
  String get noAgentsYet;

  /// Empty state call to action
  ///
  /// In en, this message translates to:
  /// **'Create your first agent!'**
  String get createYourFirstAgent;

  /// Active agent status
  ///
  /// In en, this message translates to:
  /// **'Active'**
  String get active;

  /// Agent name field label
  ///
  /// In en, this message translates to:
  /// **'Agent Name'**
  String get agentName;

  /// Emoji field label
  ///
  /// In en, this message translates to:
  /// **'Emoji'**
  String get emoji;

  /// Select emoji button
  ///
  /// In en, this message translates to:
  /// **'Select Emoji'**
  String get selectEmoji;

  /// Vibe field label
  ///
  /// In en, this message translates to:
  /// **'Vibe'**
  String get vibe;

  /// Vibe field hint
  ///
  /// In en, this message translates to:
  /// **'e.g., friendly, formal, snarky'**
  String get vibeHint;

  /// Model configuration section
  ///
  /// In en, this message translates to:
  /// **'Model Configuration'**
  String get modelConfiguration;

  /// Advanced settings expansion title
  ///
  /// In en, this message translates to:
  /// **'Advanced'**
  String get advancedSettings;

  /// Success message
  ///
  /// In en, this message translates to:
  /// **'Agent created'**
  String get agentCreated;

  /// Success message
  ///
  /// In en, this message translates to:
  /// **'Agent updated'**
  String get agentUpdated;

  /// Success message
  ///
  /// In en, this message translates to:
  /// **'Agent deleted'**
  String get agentDeleted;

  /// Agent switched message
  ///
  /// In en, this message translates to:
  /// **'Switched to {name}'**
  String switchedToAgent(String name);

  /// Delete agent confirmation
  ///
  /// In en, this message translates to:
  /// **'Delete {name}? This will remove all workspace data.'**
  String deleteAgentConfirm(String name);

  /// Agent details screen title
  ///
  /// In en, this message translates to:
  /// **'Agent Details'**
  String get agentDetails;

  /// Created date label
  ///
  /// In en, this message translates to:
  /// **'Created'**
  String get createdAt;

  /// Last used date label
  ///
  /// In en, this message translates to:
  /// **'Last Used'**
  String get lastUsed;

  /// Basic information section
  ///
  /// In en, this message translates to:
  /// **'Basic Information'**
  String get basicInformation;

  /// Switch agent modal title
  ///
  /// In en, this message translates to:
  /// **'Switch Agent'**
  String get switchToAgent;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Providers'**
  String get providers;

  /// Add provider button
  ///
  /// In en, this message translates to:
  /// **'Add provider'**
  String get addProvider;

  /// Empty providers message
  ///
  /// In en, this message translates to:
  /// **'No providers configured.'**
  String get noProvidersConfigured;

  /// Edit credentials tooltip
  ///
  /// In en, this message translates to:
  /// **'Edit credentials'**
  String get editCredentials;

  /// Default model explanation
  ///
  /// In en, this message translates to:
  /// **'The default model is used by agents that don\'t specify their own.'**
  String get defaultModelHint;

  /// Settings section for Gemini Live voice model
  ///
  /// In en, this message translates to:
  /// **'Voice call (Live)'**
  String get voiceCallModelSection;

  /// Explains Live model vs chat model
  ///
  /// In en, this message translates to:
  /// **'Used only when you tap the call button. Chat, agents, and background tasks use your normal model.'**
  String get voiceCallModelDescription;

  /// Dropdown label for voice Live model override
  ///
  /// In en, this message translates to:
  /// **'Live model'**
  String get voiceCallModelLabel;

  /// Use default Live model selection
  ///
  /// In en, this message translates to:
  /// **'Automatic'**
  String get voiceCallModelAutomatic;

  /// Settings switch title for hatch via Live
  ///
  /// In en, this message translates to:
  /// **'Bootstrap in voice call'**
  String get preferLiveVoiceBootstrapTitle;

  /// Settings switch subtitle for voice bootstrap
  ///
  /// In en, this message translates to:
  /// **'On a new empty chat with BOOTSTRAP.md, start a voice call instead of a silent text hatch (when Live is available).'**
  String get preferLiveVoiceBootstrapSubtitle;

  /// Dropdown label for Gemini Live voice name selector
  ///
  /// In en, this message translates to:
  /// **'Voice'**
  String get liveVoiceNameLabel;

  /// One-time dialog after onboarding: title for chat vs voice bootstrap
  ///
  /// In en, this message translates to:
  /// **'How would you like to get started?'**
  String get firstHatchModeChoiceTitle;

  /// One-time dialog after onboarding: explains text vs voice for first assistant setup
  ///
  /// In en, this message translates to:
  /// **'You can chat with your assistant in text, or jump into a voice conversation—like a quick call. Pick whatever feels easiest for you.'**
  String get firstHatchModeChoiceBody;

  /// Choose text-based first setup after onboarding
  ///
  /// In en, this message translates to:
  /// **'Write in chat'**
  String get firstHatchModeChoiceChatButton;

  /// Choose voice-call style first setup after onboarding
  ///
  /// In en, this message translates to:
  /// **'Talk with voice'**
  String get firstHatchModeChoiceVoiceButton;

  /// Shown under Speaking in live voice overlay: voice barge-in
  ///
  /// In en, this message translates to:
  /// **'Speak after the assistant stops (echo was interrupting them mid-speech).'**
  String get liveVoiceBargeInHint;

  /// Header title when agent has no name during live voice call
  ///
  /// In en, this message translates to:
  /// **'Live'**
  String get liveVoiceFallbackTitle;

  /// Tooltip for hang-up in live voice overlay
  ///
  /// In en, this message translates to:
  /// **'End conversation'**
  String get liveVoiceEndConversationTooltip;

  /// Live voice HUD status while connecting
  ///
  /// In en, this message translates to:
  /// **'Connecting…'**
  String get liveVoiceStatusConnecting;

  /// Live voice HUD status while a tool runs
  ///
  /// In en, this message translates to:
  /// **'Running…'**
  String get liveVoiceStatusRunning;

  /// Live voice HUD status while model outputs audio
  ///
  /// In en, this message translates to:
  /// **'Speaking…'**
  String get liveVoiceStatusSpeaking;

  /// Live voice HUD status while listening to user
  ///
  /// In en, this message translates to:
  /// **'Listening…'**
  String get liveVoiceStatusListening;

  /// Short badge label in live voice header
  ///
  /// In en, this message translates to:
  /// **'LIVE'**
  String get liveVoiceBadge;

  /// Snack when user tries to add a Live-only model as primary
  ///
  /// In en, this message translates to:
  /// **'This model is for voice calls only. Choose a chat model from the list.'**
  String get cannotAddLiveModelAsChat;

  /// Auth segment / field label for bearer token (e.g. Bedrock)
  ///
  /// In en, this message translates to:
  /// **'Bearer Token'**
  String get authBearerTokenLabel;

  /// Auth segment / field label for SigV4 access keys
  ///
  /// In en, this message translates to:
  /// **'Access Keys'**
  String get authAccessKeysLabel;

  /// Shown after model discovery on auth onboarding
  ///
  /// In en, this message translates to:
  /// **'{count} models found'**
  String authModelsFoundCount(int count);

  /// Overflow chip when more than 20 models discovered
  ///
  /// In en, this message translates to:
  /// **'+ {count} more — enter ID manually'**
  String authModelsFoundMoreManual(int count);

  /// App bar title for QR scanner tool
  ///
  /// In en, this message translates to:
  /// **'Scan QR / Barcode'**
  String get scanQrBarcodeTitle;

  /// App bar title for OAuth in-app browser
  ///
  /// In en, this message translates to:
  /// **'Sign In'**
  String get oauthSignInTitle;

  /// Browser overlay toolbar done button
  ///
  /// In en, this message translates to:
  /// **'Done'**
  String get browserOverlayDone;

  /// Shown when app bootstrap fails
  ///
  /// In en, this message translates to:
  /// **'Initialization error: {error}'**
  String appInitializationError(String error);

  /// Credentials settings screen title
  ///
  /// In en, this message translates to:
  /// **'Credentials'**
  String get credentialsScreenTitle;

  /// Credentials screen intro paragraph
  ///
  /// In en, this message translates to:
  /// **'Add multiple API keys per provider. FlutterClaw rotates between them automatically, cooling down keys that hit rate limits.'**
  String get credentialsIntroBody;

  /// Empty state when no providers exist
  ///
  /// In en, this message translates to:
  /// **'No providers configured.\nGo to Settings → Providers & Models to add one.'**
  String get credentialsNoProvidersBody;

  /// Tooltip on add-key icon in credentials list
  ///
  /// In en, this message translates to:
  /// **'Add key'**
  String get credentialsAddKeyTooltip;

  /// When provider has no rotated keys
  ///
  /// In en, this message translates to:
  /// **'No extra keys — using the key from Providers & Models.'**
  String get credentialsNoExtraKeysMessage;

  /// Add API key dialog title
  ///
  /// In en, this message translates to:
  /// **'Add {provider} key'**
  String credentialsAddProviderKeyTitle(String provider);

  /// Optional display name for a stored key
  ///
  /// In en, this message translates to:
  /// **'Label (e.g. \"Work key\")'**
  String get credentialsKeyLabelHint;

  /// Obscured API key field label
  ///
  /// In en, this message translates to:
  /// **'API key'**
  String get credentialsApiKeyFieldLabel;

  /// Security settings tile title
  ///
  /// In en, this message translates to:
  /// **'Security'**
  String get securitySettingsTitle;

  /// Security settings intro paragraph
  ///
  /// In en, this message translates to:
  /// **'Control security checks that protect against dangerous operations. These settings apply to the current session.'**
  String get securitySettingsIntro;

  /// Section header in security settings
  ///
  /// In en, this message translates to:
  /// **'TOOL EXECUTION'**
  String get securitySectionToolExecution;

  /// Toggle title for unsafe pattern blocking
  ///
  /// In en, this message translates to:
  /// **'Security pattern detection'**
  String get securityPatternDetectionTitle;

  /// Subtitle under security pattern toggle
  ///
  /// In en, this message translates to:
  /// **'Blocks dangerous patterns: shell injection, path traversal, eval/exec, XSS, deserialization.'**
  String get securityPatternDetectionSubtitle;

  /// Banner when unsafe mode is on
  ///
  /// In en, this message translates to:
  /// **'Security checks are disabled. All tool calls will execute without safety validation. Re-enable when done.'**
  String get securityUnsafeModeBanner;

  /// Section header in security settings
  ///
  /// In en, this message translates to:
  /// **'HOW IT WORKS'**
  String get securitySectionHowItWorks;

  /// How-it-works bullet
  ///
  /// In en, this message translates to:
  /// **'When a tool call matches a dangerous pattern it is blocked and the agent is told why.'**
  String get securityHowItWorksBlocked;

  /// How-it-works bullet for /unsafe
  ///
  /// In en, this message translates to:
  /// **'Use /unsafe in chat for a one-shot override that allows a single blocked call, then re-enables checks.'**
  String get securityHowItWorksUnsafeCmd;

  /// How-it-works bullet for settings toggle
  ///
  /// In en, this message translates to:
  /// **'Toggle \"Security pattern detection\" off here to disable checks for the whole session.'**
  String get securityHowItWorksToggleSession;

  /// Tooltip for model long-press
  ///
  /// In en, this message translates to:
  /// **'Hold to set as default'**
  String get holdToSetAsDefault;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Integrations'**
  String get integrations;

  /// Shortcuts integration title
  ///
  /// In en, this message translates to:
  /// **'Shortcuts Integrations'**
  String get shortcutsIntegrations;

  /// Shortcuts integration description
  ///
  /// In en, this message translates to:
  /// **'Install iOS Shortcuts to run third-party app actions'**
  String get shortcutsIntegrationsDesc;

  /// Settings section header
  ///
  /// In en, this message translates to:
  /// **'Danger zone'**
  String get dangerZone;

  /// Reset onboarding title
  ///
  /// In en, this message translates to:
  /// **'Reset & re-run onboarding'**
  String get resetOnboarding;

  /// Reset onboarding description
  ///
  /// In en, this message translates to:
  /// **'Deletes all configuration and returns to the setup wizard.'**
  String get resetOnboardingDesc;

  /// Reset confirmation dialog title
  ///
  /// In en, this message translates to:
  /// **'Reset all configuration?'**
  String get resetAllConfiguration;

  /// Reset confirmation dialog body
  ///
  /// In en, this message translates to:
  /// **'This will delete your API keys, models, and all settings. The app will return to the setup wizard.\n\nYour conversation history is not deleted.'**
  String get resetAllConfigurationDesc;

  /// Remove provider dialog title
  ///
  /// In en, this message translates to:
  /// **'Remove provider'**
  String get removeProvider;

  /// Remove provider confirmation
  ///
  /// In en, this message translates to:
  /// **'Remove credentials for {provider}?'**
  String removeProviderConfirm(String provider);

  /// Model set as default confirmation
  ///
  /// In en, this message translates to:
  /// **'{name} set as default model'**
  String modelSetAsDefault(String name);

  /// Attach menu option
  ///
  /// In en, this message translates to:
  /// **'Photo / Image'**
  String get photoImage;

  /// Attach menu option
  ///
  /// In en, this message translates to:
  /// **'Document (PDF / TXT)'**
  String get documentPdfTxt;

  /// Document open error
  ///
  /// In en, this message translates to:
  /// **'Could not open document: {error}'**
  String couldNotOpenDocument(String error);

  /// Retry button
  ///
  /// In en, this message translates to:
  /// **'Retry'**
  String get retry;

  /// Gateway stopped snackbar
  ///
  /// In en, this message translates to:
  /// **'Gateway stopped'**
  String get gatewayStopped;

  /// Gateway started snackbar
  ///
  /// In en, this message translates to:
  /// **'Gateway started successfully!'**
  String get gatewayStarted;

  /// Gateway failure snackbar
  ///
  /// In en, this message translates to:
  /// **'Gateway failed: {error}'**
  String gatewayFailed(String error);

  /// Generic exception message
  ///
  /// In en, this message translates to:
  /// **'Exception: {error}'**
  String exceptionError(String error);

  /// Pairing approved snackbar
  ///
  /// In en, this message translates to:
  /// **'Pairing request approved'**
  String get pairingRequestApproved;

  /// Pairing rejected snackbar
  ///
  /// In en, this message translates to:
  /// **'Pairing request rejected'**
  String get pairingRequestRejected;

  /// Add device dialog title
  ///
  /// In en, this message translates to:
  /// **'Add Device'**
  String get addDevice;

  /// Telegram config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'Telegram configuration saved'**
  String get telegramConfigSaved;

  /// Discord config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'Discord configuration saved'**
  String get discordConfigSaved;

  /// Security method section header
  ///
  /// In en, this message translates to:
  /// **'Security Method'**
  String get securityMethod;

  /// Security mode option
  ///
  /// In en, this message translates to:
  /// **'Pairing (Recommended)'**
  String get pairingRecommended;

  /// Pairing mode description
  ///
  /// In en, this message translates to:
  /// **'New users get a pairing code. You approve or reject them.'**
  String get pairingDescription;

  /// Security mode option
  ///
  /// In en, this message translates to:
  /// **'Allowlist'**
  String get allowlistTitle;

  /// Allowlist mode description
  ///
  /// In en, this message translates to:
  /// **'Only specific user IDs can access the bot.'**
  String get allowlistDescription;

  /// Security mode option
  ///
  /// In en, this message translates to:
  /// **'Open'**
  String get openAccess;

  /// Open access description
  ///
  /// In en, this message translates to:
  /// **'Anyone can use the bot immediately (not recommended).'**
  String get openAccessDescription;

  /// Security mode option
  ///
  /// In en, this message translates to:
  /// **'Disabled'**
  String get disabledAccess;

  /// Disabled access description
  ///
  /// In en, this message translates to:
  /// **'No DMs allowed. Bot will not respond to any messages.'**
  String get disabledAccessDescription;

  /// Approved devices section header
  ///
  /// In en, this message translates to:
  /// **'Approved Devices'**
  String get approvedDevices;

  /// Empty approved devices
  ///
  /// In en, this message translates to:
  /// **'No approved devices yet'**
  String get noApprovedDevicesYet;

  /// Empty devices hint
  ///
  /// In en, this message translates to:
  /// **'Devices will appear here after you approve their pairing requests'**
  String get devicesAppearAfterApproval;

  /// Empty allowed users
  ///
  /// In en, this message translates to:
  /// **'No allowed users configured'**
  String get noAllowedUsersConfigured;

  /// Empty allowed users hint
  ///
  /// In en, this message translates to:
  /// **'Add user IDs to allow them to use the bot'**
  String get addUserIdsHint;

  /// Remove device dialog title
  ///
  /// In en, this message translates to:
  /// **'Remove device?'**
  String get removeDevice;

  /// Remove device confirmation
  ///
  /// In en, this message translates to:
  /// **'Remove access for {name}?'**
  String removeAccessFor(String name);

  /// Saving button state
  ///
  /// In en, this message translates to:
  /// **'Saving...'**
  String get saving;

  /// Channels section label in gateway screen
  ///
  /// In en, this message translates to:
  /// **'Channels'**
  String get channelsLabel;

  /// ClawHub account dialog title
  ///
  /// In en, this message translates to:
  /// **'ClawHub Account'**
  String get clawHubAccount;

  /// Logged in status message
  ///
  /// In en, this message translates to:
  /// **'You are currently logged in to ClawHub.'**
  String get loggedInToClawHub;

  /// Logged out snackbar
  ///
  /// In en, this message translates to:
  /// **'Logged out from ClawHub'**
  String get loggedOutFromClawHub;

  /// Login button
  ///
  /// In en, this message translates to:
  /// **'Login'**
  String get login;

  /// Logout button
  ///
  /// In en, this message translates to:
  /// **'Logout'**
  String get logout;

  /// Connect button
  ///
  /// In en, this message translates to:
  /// **'Connect'**
  String get connect;

  /// ClawHub token hint
  ///
  /// In en, this message translates to:
  /// **'Paste your ClawHub API token'**
  String get pasteClawHubToken;

  /// Token validation message
  ///
  /// In en, this message translates to:
  /// **'Please enter an API token'**
  String get pleaseEnterApiToken;

  /// Connection success snackbar
  ///
  /// In en, this message translates to:
  /// **'Successfully connected to ClawHub'**
  String get successfullyConnected;

  /// Browse skills button label
  ///
  /// In en, this message translates to:
  /// **'Browse Skills'**
  String get browseSkillsButton;

  /// Install skill button
  ///
  /// In en, this message translates to:
  /// **'Install Skill'**
  String get installSkill;

  /// Incompatible skill dialog title
  ///
  /// In en, this message translates to:
  /// **'Incompatible Skill'**
  String get incompatibleSkill;

  /// Incompatible skill dialog body
  ///
  /// In en, this message translates to:
  /// **'This skill cannot run on mobile (iOS/Android).\n\n{reason}'**
  String incompatibleSkillDesc(String reason);

  /// Compatibility warning dialog title
  ///
  /// In en, this message translates to:
  /// **'Compatibility Warning'**
  String get compatibilityWarning;

  /// Compatibility warning dialog body
  ///
  /// In en, this message translates to:
  /// **'This skill was designed for desktop and may not work as-is on mobile.\n\n{reason}\n\nWould you like to install an adapted version optimized for mobile?'**
  String compatibilityWarningDesc(String reason);

  /// OK button
  ///
  /// In en, this message translates to:
  /// **'OK'**
  String get ok;

  /// Install original button
  ///
  /// In en, this message translates to:
  /// **'Install Original'**
  String get installOriginal;

  /// Install adapted button
  ///
  /// In en, this message translates to:
  /// **'Install Adapted'**
  String get installAdapted;

  /// Reset session dialog title
  ///
  /// In en, this message translates to:
  /// **'Reset Session'**
  String get resetSession;

  /// Reset session confirmation
  ///
  /// In en, this message translates to:
  /// **'Reset session \"{key}\"? This will clear all messages.'**
  String resetSessionConfirm(String key);

  /// Session reset snackbar
  ///
  /// In en, this message translates to:
  /// **'Session reset'**
  String get sessionReset;

  /// Active sessions section header
  ///
  /// In en, this message translates to:
  /// **'Active Sessions'**
  String get activeSessions;

  /// Scheduled tasks section header
  ///
  /// In en, this message translates to:
  /// **'Scheduled Tasks'**
  String get scheduledTasks;

  /// Default badge label
  ///
  /// In en, this message translates to:
  /// **'Default'**
  String get defaultBadge;

  /// Generic error message
  ///
  /// In en, this message translates to:
  /// **'Error: {error}'**
  String errorGeneric(String error);

  /// File saved snackbar
  ///
  /// In en, this message translates to:
  /// **'{fileName} saved'**
  String fileSaved(String fileName);

  /// File save error
  ///
  /// In en, this message translates to:
  /// **'Error saving file: {error}'**
  String errorSavingFile(String error);

  /// Cannot delete last agent error
  ///
  /// In en, this message translates to:
  /// **'Cannot delete the last agent'**
  String get cannotDeleteLastAgent;

  /// Close button
  ///
  /// In en, this message translates to:
  /// **'Close'**
  String get close;

  /// Validation error when name is empty
  ///
  /// In en, this message translates to:
  /// **'Name is required'**
  String get nameIsRequired;

  /// Model validation error
  ///
  /// In en, this message translates to:
  /// **'Please select a model'**
  String get pleaseSelectModel;

  /// Temperature slider label
  ///
  /// In en, this message translates to:
  /// **'Temperature: {value}'**
  String temperatureLabel(String value);

  /// Max tokens field label
  ///
  /// In en, this message translates to:
  /// **'Max Tokens'**
  String get maxTokens;

  /// Max tokens validation error
  ///
  /// In en, this message translates to:
  /// **'Max tokens is required'**
  String get maxTokensRequired;

  /// Number validation error
  ///
  /// In en, this message translates to:
  /// **'Must be a positive number'**
  String get mustBePositiveNumber;

  /// Max iterations field label
  ///
  /// In en, this message translates to:
  /// **'Max Tool Iterations'**
  String get maxToolIterations;

  /// Max iterations validation error
  ///
  /// In en, this message translates to:
  /// **'Max iterations is required'**
  String get maxIterationsRequired;

  /// Workspace restriction toggle
  ///
  /// In en, this message translates to:
  /// **'Restrict to Workspace'**
  String get restrictToWorkspace;

  /// Workspace restriction description
  ///
  /// In en, this message translates to:
  /// **'Limit file operations to agent workspace'**
  String get restrictToWorkspaceDesc;

  /// Long no models message
  ///
  /// In en, this message translates to:
  /// **'Please add at least one model in Settings before creating an agent.'**
  String get noModelsConfiguredLong;

  /// Provider not selected placeholder
  ///
  /// In en, this message translates to:
  /// **'Select a provider first'**
  String get selectProviderFirst;

  /// Skip button
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skip;

  /// Continue button
  ///
  /// In en, this message translates to:
  /// **'Continue'**
  String get continueButton;

  /// Accessibility page title
  ///
  /// In en, this message translates to:
  /// **'UI Automation'**
  String get uiAutomation;

  /// UI automation description
  ///
  /// In en, this message translates to:
  /// **'FlutterClaw can control your screen on your behalf — tapping buttons, filling forms, scrolling, and automating repetitive tasks across any app.'**
  String get uiAutomationDesc;

  /// Accessibility service note
  ///
  /// In en, this message translates to:
  /// **'This requires enabling the Accessibility Service in Android Settings. You can skip this and enable it later.'**
  String get uiAutomationAccessibilityNote;

  /// Open accessibility settings button
  ///
  /// In en, this message translates to:
  /// **'Open Accessibility Settings'**
  String get openAccessibilitySettings;

  /// Skip for now button
  ///
  /// In en, this message translates to:
  /// **'Skip for now'**
  String get skipForNow;

  /// Permission check status
  ///
  /// In en, this message translates to:
  /// **'Checking permission…'**
  String get checkingPermission;

  /// Accessibility enabled status
  ///
  /// In en, this message translates to:
  /// **'Accessibility Service is enabled'**
  String get accessibilityEnabled;

  /// Accessibility not enabled status
  ///
  /// In en, this message translates to:
  /// **'Accessibility Service is not enabled'**
  String get accessibilityNotEnabled;

  /// Explore integrations button
  ///
  /// In en, this message translates to:
  /// **'Explore Integrations'**
  String get exploreIntegrations;

  /// Request timeout error
  ///
  /// In en, this message translates to:
  /// **'Request timed out'**
  String get requestTimedOut;

  /// Shortcuts screen title
  ///
  /// In en, this message translates to:
  /// **'My Shortcuts'**
  String get myShortcuts;

  /// Add shortcut button/dialog title
  ///
  /// In en, this message translates to:
  /// **'Add Shortcut'**
  String get addShortcut;

  /// Empty shortcuts message
  ///
  /// In en, this message translates to:
  /// **'No shortcuts yet'**
  String get noShortcutsYet;

  /// Shortcuts empty state instructions
  ///
  /// In en, this message translates to:
  /// **'Create a shortcut in the iOS Shortcuts app, add the callback action at the end, then register it here so the AI can run it.'**
  String get shortcutsInstructions;

  /// Shortcut name field label
  ///
  /// In en, this message translates to:
  /// **'Shortcut name'**
  String get shortcutName;

  /// Shortcut name hint
  ///
  /// In en, this message translates to:
  /// **'Exact name from the Shortcuts app'**
  String get shortcutNameHint;

  /// Optional description field label
  ///
  /// In en, this message translates to:
  /// **'Description (optional)'**
  String get descriptionOptional;

  /// Shortcut description hint
  ///
  /// In en, this message translates to:
  /// **'What does this shortcut do?'**
  String get whatDoesShortcutDo;

  /// Callback setup section title
  ///
  /// In en, this message translates to:
  /// **'Callback setup'**
  String get callbackSetup;

  /// Callback setup instructions
  ///
  /// In en, this message translates to:
  /// **'Each shortcut must end with:\n① Get Value for Key → \"callbackUrl\" (from Shortcut Input parsed as dict)\n② Open URLs ← output of ①'**
  String get callbackInstructions;

  /// App channel label
  ///
  /// In en, this message translates to:
  /// **'App'**
  String get channelApp;

  /// Heartbeat channel label
  ///
  /// In en, this message translates to:
  /// **'Heartbeat'**
  String get channelHeartbeat;

  /// Cron channel label
  ///
  /// In en, this message translates to:
  /// **'Cron'**
  String get channelCron;

  /// Subagent channel label
  ///
  /// In en, this message translates to:
  /// **'Subagent'**
  String get channelSubagent;

  /// System channel label
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get channelSystem;

  /// Seconds ago time format
  ///
  /// In en, this message translates to:
  /// **'{seconds}s ago'**
  String secondsAgo(int seconds);

  /// Messages abbreviation
  ///
  /// In en, this message translates to:
  /// **'msgs'**
  String get messagesAbbrev;

  /// Error shown when the user tries to add a duplicate model
  ///
  /// In en, this message translates to:
  /// **'This model is already in your list'**
  String get modelAlreadyAdded;

  /// Slack validation error
  ///
  /// In en, this message translates to:
  /// **'Both tokens are required'**
  String get bothTokensRequired;

  /// Slack config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'Slack saved — restart the gateway to connect'**
  String get slackSavedRestart;

  /// Slack config screen title
  ///
  /// In en, this message translates to:
  /// **'Slack Configuration'**
  String get slackConfiguration;

  /// Setup section title
  ///
  /// In en, this message translates to:
  /// **'Setup'**
  String get setupTitle;

  /// Slack setup instructions
  ///
  /// In en, this message translates to:
  /// **'1. Create a Slack App at api.slack.com/apps\n2. Enable Socket Mode → generate App-Level Token (xapp-…)\n   with scope: connections:write\n3. Add Bot Token Scopes: chat:write, channels:history,\n   groups:history, im:history, mpim:history\n4. Install app to workspace → copy Bot Token (xoxb-…)'**
  String get slackSetupInstructions;

  /// Slack bot token label
  ///
  /// In en, this message translates to:
  /// **'Bot Token (xoxb-…)'**
  String get botTokenXoxb;

  /// Slack app-level token label
  ///
  /// In en, this message translates to:
  /// **'App-Level Token (xapp-…)'**
  String get appLevelToken;

  /// Signal validation error
  ///
  /// In en, this message translates to:
  /// **'API URL and phone number are required'**
  String get apiUrlPhoneRequired;

  /// Signal config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'Signal saved — restart gateway to connect'**
  String get signalSavedRestart;

  /// Signal config screen title
  ///
  /// In en, this message translates to:
  /// **'Signal Configuration'**
  String get signalConfiguration;

  /// Requirements section title
  ///
  /// In en, this message translates to:
  /// **'Requirements'**
  String get requirementsTitle;

  /// Signal setup requirements
  ///
  /// In en, this message translates to:
  /// **'Requires signal-cli-rest-api running on a server:\n\n  docker run -p 8080:8080 \\\n    -v /data:/home/.local/share/signal-cli \\\n    bbernhard/signal-cli-rest-api\n\nRegister/link your Signal number via the REST API, then enter the URL and your phone number below.'**
  String get signalRequirements;

  /// Signal API URL label
  ///
  /// In en, this message translates to:
  /// **'signal-cli-rest-api URL'**
  String get signalApiUrl;

  /// Signal phone number label
  ///
  /// In en, this message translates to:
  /// **'Your Signal phone number'**
  String get signalPhoneNumber;

  /// User ID field label
  ///
  /// In en, this message translates to:
  /// **'User ID'**
  String get userIdLabel;

  /// Discord user ID hint
  ///
  /// In en, this message translates to:
  /// **'Enter Discord user ID'**
  String get enterDiscordUserId;

  /// Telegram user ID hint
  ///
  /// In en, this message translates to:
  /// **'Enter Telegram user ID'**
  String get enterTelegramUserId;

  /// Discord bot token hint
  ///
  /// In en, this message translates to:
  /// **'From Discord Developer Portal'**
  String get fromDiscordDevPortal;

  /// Allowed user IDs section title
  ///
  /// In en, this message translates to:
  /// **'Allowed User IDs'**
  String get allowedUserIdsTitle;

  /// Approved device subtitle
  ///
  /// In en, this message translates to:
  /// **'Approved device'**
  String get approvedDevice;

  /// Allowed user subtitle
  ///
  /// In en, this message translates to:
  /// **'Allowed user'**
  String get allowedUser;

  /// Help section title
  ///
  /// In en, this message translates to:
  /// **'How to get your bot token'**
  String get howToGetBotToken;

  /// Discord token help instructions
  ///
  /// In en, this message translates to:
  /// **'1. Go to Discord Developer Portal\n2. Create a new application and bot\n3. Copy the token and paste it above\n4. Enable Message Content Intent'**
  String get discordTokenInstructions;

  /// Telegram token help instructions
  ///
  /// In en, this message translates to:
  /// **'1. Open Telegram and search for @BotFather\n2. Send /newbot and follow the instructions\n3. Copy the token and paste it above'**
  String get telegramTokenInstructions;

  /// Telegram token hint
  ///
  /// In en, this message translates to:
  /// **'Get from @BotFather'**
  String get fromBotFatherHint;

  /// Gateway access token title
  ///
  /// In en, this message translates to:
  /// **'Access token'**
  String get accessTokenLabel;

  /// No token set message
  ///
  /// In en, this message translates to:
  /// **'Not set — open access (loopback only)'**
  String get notSetOpenAccess;

  /// Gateway access token dialog title
  ///
  /// In en, this message translates to:
  /// **'Gateway access token'**
  String get gatewayAccessToken;

  /// Token field label
  ///
  /// In en, this message translates to:
  /// **'Token'**
  String get tokenFieldLabel;

  /// Token field hint
  ///
  /// In en, this message translates to:
  /// **'Leave empty to disable auth'**
  String get leaveEmptyDisableAuth;

  /// Tool policies screen title
  ///
  /// In en, this message translates to:
  /// **'Tool Policies'**
  String get toolPolicies;

  /// Tool policies description
  ///
  /// In en, this message translates to:
  /// **'Control what the agent can access. Disabled tools are hidden from the AI and blocked at runtime.'**
  String get toolPoliciesDesc;

  /// Tool category
  ///
  /// In en, this message translates to:
  /// **'Privacy & Sensors'**
  String get privacySensors;

  /// Tool category
  ///
  /// In en, this message translates to:
  /// **'Network'**
  String get networkCategory;

  /// Tool category
  ///
  /// In en, this message translates to:
  /// **'System'**
  String get systemCategory;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Take Photos'**
  String get toolTakePhotos;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to take photos using the camera'**
  String get toolTakePhotosDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Record Video'**
  String get toolRecordVideo;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to record video'**
  String get toolRecordVideoDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Location'**
  String get toolLocation;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to read your current GPS location'**
  String get toolLocationDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Health Data'**
  String get toolHealthData;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to read health/fitness data'**
  String get toolHealthDataDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Contacts'**
  String get toolContacts;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to search your contacts'**
  String get toolContactsDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Screenshots'**
  String get toolScreenshots;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to take screenshots of the screen'**
  String get toolScreenshotsDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Web Fetch'**
  String get toolWebFetch;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to fetch content from URLs'**
  String get toolWebFetchDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Web Search'**
  String get toolWebSearch;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to search the web'**
  String get toolWebSearchDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'HTTP Requests'**
  String get toolHttpRequests;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to make arbitrary HTTP requests'**
  String get toolHttpRequestsDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Sandbox Shell'**
  String get toolSandboxShell;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to run shell commands in the sandbox'**
  String get toolSandboxShellDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Image Generation'**
  String get toolImageGeneration;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to generate images via AI'**
  String get toolImageGenerationDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Launch Apps'**
  String get toolLaunchApps;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to open installed apps'**
  String get toolLaunchAppsDesc;

  /// Tool label
  ///
  /// In en, this message translates to:
  /// **'Launch Intents'**
  String get toolLaunchIntents;

  /// Tool description
  ///
  /// In en, this message translates to:
  /// **'Allow the agent to fire Android intents (deep links, system screens)'**
  String get toolLaunchIntentsDesc;

  /// Rename session dialog title
  ///
  /// In en, this message translates to:
  /// **'Rename session'**
  String get renameSession;

  /// Session rename hint
  ///
  /// In en, this message translates to:
  /// **'My conversation name'**
  String get myConversationName;

  /// Rename menu action
  ///
  /// In en, this message translates to:
  /// **'Rename'**
  String get renameAction;

  /// Transcription error
  ///
  /// In en, this message translates to:
  /// **'Could not transcribe audio'**
  String get couldNotTranscribeAudio;

  /// Stop recording tooltip
  ///
  /// In en, this message translates to:
  /// **'Stop recording'**
  String get stopRecording;

  /// Voice input tooltip
  ///
  /// In en, this message translates to:
  /// **'Voice input'**
  String get voiceInput;

  /// Context menu TTS action
  ///
  /// In en, this message translates to:
  /// **'Speak'**
  String get speakMessage;

  /// Context menu stop TTS action
  ///
  /// In en, this message translates to:
  /// **'Stop speaking'**
  String get stopSpeaking;

  /// Context menu select text action
  ///
  /// In en, this message translates to:
  /// **'Select Text'**
  String get selectText;

  /// Snackbar after copying a message
  ///
  /// In en, this message translates to:
  /// **'Message copied'**
  String get messageCopied;

  /// Copy button tooltip
  ///
  /// In en, this message translates to:
  /// **'Copy'**
  String get copyTooltip;

  /// Commands button tooltip
  ///
  /// In en, this message translates to:
  /// **'Commands'**
  String get commandsTooltip;

  /// Settings tile title
  ///
  /// In en, this message translates to:
  /// **'Providers & Models'**
  String get providersAndModels;

  /// Models configured count
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 model configured} other{{count} models configured}}'**
  String modelsConfiguredCount(int count);

  /// Gateway auto-start status
  ///
  /// In en, this message translates to:
  /// **'Auto-start enabled'**
  String get autoStartEnabledLabel;

  /// Gateway auto-start off status
  ///
  /// In en, this message translates to:
  /// **'Auto-start off'**
  String get autoStartOffLabel;

  /// Tool policies all enabled
  ///
  /// In en, this message translates to:
  /// **'All tools enabled'**
  String get allToolsEnabled;

  /// Tools disabled count
  ///
  /// In en, this message translates to:
  /// **'{count, plural, =1{1 tool disabled} other{{count} tools disabled}}'**
  String toolsDisabledCount(int count);

  /// Settings About row: app name and runtime version from PackageInfo
  ///
  /// In en, this message translates to:
  /// **'{appName} v{version} ({buildNumber})'**
  String appVersionSubtitle(String appName, String version, String buildNumber);

  /// Link label for flutterclaw.ai in About
  ///
  /// In en, this message translates to:
  /// **'Official website'**
  String get officialWebsite;

  /// Empty pairing requests
  ///
  /// In en, this message translates to:
  /// **'No pending pairing requests'**
  String get noPendingPairingRequests;

  /// Pairing requests section title
  ///
  /// In en, this message translates to:
  /// **'Pairing Requests'**
  String get pairingRequestsTitle;

  /// Gateway starting status
  ///
  /// In en, this message translates to:
  /// **'Starting gateway...'**
  String get gatewayStartingStatus;

  /// Gateway retrying status
  ///
  /// In en, this message translates to:
  /// **'Retrying gateway start...'**
  String get gatewayRetryingStatus;

  /// Gateway error fallback
  ///
  /// In en, this message translates to:
  /// **'Error starting gateway'**
  String get errorStartingGateway;

  /// Gateway running status
  ///
  /// In en, this message translates to:
  /// **'Running'**
  String get runningStatus;

  /// Gateway stopped status
  ///
  /// In en, this message translates to:
  /// **'Stopped'**
  String get stoppedStatus;

  /// Channel not set up status
  ///
  /// In en, this message translates to:
  /// **'Not set up'**
  String get notSetUpStatus;

  /// Channel configured status
  ///
  /// In en, this message translates to:
  /// **'Saved — not connected'**
  String get configuredStatus;

  /// WhatsApp config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'WhatsApp configuration saved'**
  String get whatsAppConfigSaved;

  /// WhatsApp disconnected snackbar
  ///
  /// In en, this message translates to:
  /// **'WhatsApp disconnected'**
  String get whatsAppDisconnected;

  /// WhatsApp screen title
  ///
  /// In en, this message translates to:
  /// **'WhatsApp'**
  String get whatsAppTitle;

  /// Applying settings button state
  ///
  /// In en, this message translates to:
  /// **'Applying...'**
  String get applyingSettings;

  /// Reconnect button label
  ///
  /// In en, this message translates to:
  /// **'Reconnect WhatsApp'**
  String get reconnectWhatsApp;

  /// Save settings button label
  ///
  /// In en, this message translates to:
  /// **'Save Settings'**
  String get saveSettingsLabel;

  /// Apply and restart button label
  ///
  /// In en, this message translates to:
  /// **'Apply Settings & Restart'**
  String get applySettingsRestart;

  /// WhatsApp mode section title
  ///
  /// In en, this message translates to:
  /// **'WhatsApp Mode'**
  String get whatsAppMode;

  /// WhatsApp mode option
  ///
  /// In en, this message translates to:
  /// **'My personal number'**
  String get myPersonalNumber;

  /// Personal number description
  ///
  /// In en, this message translates to:
  /// **'Messages you send to your own WhatsApp chat wake the agent.'**
  String get myPersonalNumberDesc;

  /// WhatsApp mode option
  ///
  /// In en, this message translates to:
  /// **'Dedicated bot account'**
  String get dedicatedBotAccount;

  /// Dedicated bot description
  ///
  /// In en, this message translates to:
  /// **'Messages sent from the linked account itself are ignored as outbound.'**
  String get dedicatedBotAccountDesc;

  /// Allowed numbers section title
  ///
  /// In en, this message translates to:
  /// **'Allowed Numbers'**
  String get allowedNumbers;

  /// Add number dialog title
  ///
  /// In en, this message translates to:
  /// **'Add Number'**
  String get addNumberTitle;

  /// Phone number field label
  ///
  /// In en, this message translates to:
  /// **'Phone number / JID'**
  String get phoneNumberJid;

  /// Empty allowed numbers
  ///
  /// In en, this message translates to:
  /// **'No allowed numbers configured'**
  String get noAllowedNumbersConfigured;

  /// Empty approved devices hint
  ///
  /// In en, this message translates to:
  /// **'Devices appear here after you approve pairing requests'**
  String get devicesAppearAfterPairing;

  /// Empty allowed numbers hint
  ///
  /// In en, this message translates to:
  /// **'Add phone numbers to allow them to use the bot'**
  String get addPhoneNumbersHint;

  /// Allowed number subtitle
  ///
  /// In en, this message translates to:
  /// **'Allowed number'**
  String get allowedNumber;

  /// WhatsApp help section title
  ///
  /// In en, this message translates to:
  /// **'How to connect'**
  String get howToConnect;

  /// WhatsApp connect instructions
  ///
  /// In en, this message translates to:
  /// **'1. Tap \"Connect WhatsApp\" above\n2. A QR code will appear — scan it with WhatsApp\n   (Settings → Linked Devices → Link a Device)\n3. Once connected, incoming messages are routed\n   to your active AI agent automatically'**
  String get whatsAppConnectInstructions;

  /// WhatsApp pairing description
  ///
  /// In en, this message translates to:
  /// **'New senders get a pairing code. You approve them.'**
  String get whatsAppPairingDesc;

  /// WhatsApp allowlist description
  ///
  /// In en, this message translates to:
  /// **'Only specific phone numbers can message the bot.'**
  String get whatsAppAllowlistDesc;

  /// WhatsApp open access description
  ///
  /// In en, this message translates to:
  /// **'Anyone who messages you can use the bot.'**
  String get whatsAppOpenDesc;

  /// WhatsApp disabled description
  ///
  /// In en, this message translates to:
  /// **'Bot will not respond to any incoming messages.'**
  String get whatsAppDisabledDesc;

  /// WhatsApp session expired message
  ///
  /// In en, this message translates to:
  /// **'Session expired. Tap \"Reconnect\" below to scan a fresh QR code.'**
  String get sessionExpiredRelink;

  /// WhatsApp idle description
  ///
  /// In en, this message translates to:
  /// **'Tap \"Connect WhatsApp\" below to link your account.'**
  String get connectWhatsAppBelow;

  /// Connecting description when restart is pending
  ///
  /// In en, this message translates to:
  /// **'WhatsApp accepted the QR. Finalizing the link...'**
  String get whatsAppAcceptedQr;

  /// Connecting description in WhatsApp pairing card
  ///
  /// In en, this message translates to:
  /// **'Waiting for WhatsApp to complete the link...'**
  String get waitingForWhatsApp;

  /// Temperature slider label
  ///
  /// In en, this message translates to:
  /// **'Focused'**
  String get focusedLabel;

  /// Temperature slider label
  ///
  /// In en, this message translates to:
  /// **'Balanced'**
  String get balancedLabel;

  /// Temperature slider label
  ///
  /// In en, this message translates to:
  /// **'Creative'**
  String get creativeLabel;

  /// Temperature description
  ///
  /// In en, this message translates to:
  /// **'Precise'**
  String get preciseLabel;

  /// Temperature description
  ///
  /// In en, this message translates to:
  /// **'Expressive'**
  String get expressiveLabel;

  /// Browse button label
  ///
  /// In en, this message translates to:
  /// **'Browse'**
  String get browseLabel;

  /// API token field label
  ///
  /// In en, this message translates to:
  /// **'API Token'**
  String get apiTokenLabel;

  /// ClawHub connection title
  ///
  /// In en, this message translates to:
  /// **'Connect to ClawHub'**
  String get connectToClawHub;

  /// ClawHub login banner
  ///
  /// In en, this message translates to:
  /// **'Login to ClawHub to access premium skills and install packages'**
  String get clawHubLoginHint;

  /// API token help title
  ///
  /// In en, this message translates to:
  /// **'How to get your API token:'**
  String get howToGetApiToken;

  /// ClawHub token help
  ///
  /// In en, this message translates to:
  /// **'1. Visit clawhub.ai and login with GitHub\n2. Run \"clawhub login\" in terminal\n3. Copy your token and paste it here'**
  String get clawHubApiTokenInstructions;

  /// Connection failure message
  ///
  /// In en, this message translates to:
  /// **'Connection failed: {error}'**
  String connectionFailed(String error);

  /// Cron job run count
  ///
  /// In en, this message translates to:
  /// **'{count} runs'**
  String cronJobRuns(int count);

  /// Next run time display
  ///
  /// In en, this message translates to:
  /// **'Next run: {time}'**
  String nextRunLabel(String time);

  /// Last error display
  ///
  /// In en, this message translates to:
  /// **'Last error: {error}'**
  String lastErrorLabel(String error);

  /// Cron job task hint
  ///
  /// In en, this message translates to:
  /// **'Instructions for the agent when this job fires…'**
  String get cronJobHintText;

  /// Accessibility page title
  ///
  /// In en, this message translates to:
  /// **'Android Permissions'**
  String get androidPermissions;

  /// Android permissions description
  ///
  /// In en, this message translates to:
  /// **'FlutterClaw can control your screen on your behalf — tapping buttons, filling forms, scrolling, and automating repetitive tasks across any app.'**
  String get androidPermissionsDesc;

  /// Permissions skip note
  ///
  /// In en, this message translates to:
  /// **'Two permissions are needed for the full experience. You can skip this and enable them later in Settings.'**
  String get twoPermissionsNeeded;

  /// Accessibility service title
  ///
  /// In en, this message translates to:
  /// **'Accessibility Service'**
  String get accessibilityService;

  /// Accessibility service description
  ///
  /// In en, this message translates to:
  /// **'Allows tapping, swiping, typing, and reading screen content'**
  String get accessibilityServiceDesc;

  /// Overlay permission title
  ///
  /// In en, this message translates to:
  /// **'Display Over Other Apps'**
  String get displayOverOtherApps;

  /// Overlay permission description
  ///
  /// In en, this message translates to:
  /// **'Shows a floating status chip so you can see what the agent is doing'**
  String get displayOverOtherAppsDesc;

  /// Change default model dialog title
  ///
  /// In en, this message translates to:
  /// **'Change default model'**
  String get changeDefaultModel;

  /// Set model as default description
  ///
  /// In en, this message translates to:
  /// **'Set {name} as the default model.'**
  String setModelAsDefault(String name);

  /// Update agents checkbox
  ///
  /// In en, this message translates to:
  /// **'Also update {count} agent{count, plural, =1{} other{s}}'**
  String alsoUpdateAgents(int count);

  /// Start new sessions checkbox
  ///
  /// In en, this message translates to:
  /// **'Start new sessions'**
  String get startNewSessions;

  /// Archive conversations note
  ///
  /// In en, this message translates to:
  /// **'Current conversations will be archived'**
  String get currentConversationsArchived;

  /// Apply button
  ///
  /// In en, this message translates to:
  /// **'Apply'**
  String get applyAction;

  /// Apply model dialog title
  ///
  /// In en, this message translates to:
  /// **'Apply {name}?'**
  String applyModelQuestion(String name);

  /// Set as default model checkbox
  ///
  /// In en, this message translates to:
  /// **'Set as default model'**
  String get setAsDefaultModel;

  /// Default model subtitle
  ///
  /// In en, this message translates to:
  /// **'Used by agents without a specific model'**
  String get usedByAgentsWithout;

  /// Apply to agents checkbox
  ///
  /// In en, this message translates to:
  /// **'Apply to {count} agent{count, plural, =1{} other{s}}'**
  String applyToAgents(int count);

  /// Provider authenticated message
  ///
  /// In en, this message translates to:
  /// **'Provider already authenticated — no API key needed.'**
  String get providerAlreadyAuth;

  /// Select from model list button
  ///
  /// In en, this message translates to:
  /// **'Select from list'**
  String get selectFromList;

  /// Custom model ID button
  ///
  /// In en, this message translates to:
  /// **'Enter a custom model ID'**
  String get enterCustomModelId;

  /// Remove skill dialog title
  ///
  /// In en, this message translates to:
  /// **'Remove skill?'**
  String get removeSkillTitle;

  /// Skills empty state hint
  ///
  /// In en, this message translates to:
  /// **'Browse ClawHub to discover and install skills'**
  String get browseClawHubToDiscover;

  /// Add device tooltip
  ///
  /// In en, this message translates to:
  /// **'Add device'**
  String get addDeviceTooltip;

  /// Add number tooltip
  ///
  /// In en, this message translates to:
  /// **'Add number'**
  String get addNumberTooltip;

  /// Search skills hint
  ///
  /// In en, this message translates to:
  /// **'Search skills...'**
  String get searchSkillsHint;

  /// Login to ClawHub tooltip
  ///
  /// In en, this message translates to:
  /// **'Login to ClawHub'**
  String get loginToClawHub;

  /// Account tooltip
  ///
  /// In en, this message translates to:
  /// **'Account'**
  String get accountTooltip;

  /// Edit menu action
  ///
  /// In en, this message translates to:
  /// **'Edit'**
  String get editAction;

  /// Set as default menu action
  ///
  /// In en, this message translates to:
  /// **'Set as default'**
  String get setAsDefaultAction;

  /// Choose provider section title
  ///
  /// In en, this message translates to:
  /// **'Choose provider'**
  String get chooseProviderTitle;

  /// API Key section title
  ///
  /// In en, this message translates to:
  /// **'API Key'**
  String get apiKeyTitle;

  /// Slack config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'Slack configuration saved'**
  String get slackConfigSaved;

  /// Signal config saved snackbar
  ///
  /// In en, this message translates to:
  /// **'Signal configuration saved'**
  String get signalConfigSaved;

  /// ID display prefix
  ///
  /// In en, this message translates to:
  /// **'ID: {id}'**
  String idPrefix(String id);

  /// Add device tooltip for allowlist
  ///
  /// In en, this message translates to:
  /// **'Add device'**
  String get addDeviceHint;

  /// Skip button in dialog
  ///
  /// In en, this message translates to:
  /// **'Skip'**
  String get skipAction;

  /// MCP Servers screen title
  ///
  /// In en, this message translates to:
  /// **'MCP Servers'**
  String get mcpServers;

  /// Empty state title for MCP servers list
  ///
  /// In en, this message translates to:
  /// **'No MCP servers configured'**
  String get noMcpServersConfigured;

  /// Empty state hint for MCP servers list
  ///
  /// In en, this message translates to:
  /// **'Add MCP servers to give your agent access to tools from GitHub, Notion, Slack, databases, and more.'**
  String get mcpServersEmptyHint;

  /// Button label to add an MCP server
  ///
  /// In en, this message translates to:
  /// **'Add MCP Server'**
  String get addMcpServer;

  /// Screen title when editing an MCP server
  ///
  /// In en, this message translates to:
  /// **'Edit MCP Server'**
  String get editMcpServer;

  /// Dialog title to remove an MCP server
  ///
  /// In en, this message translates to:
  /// **'Remove MCP Server'**
  String get removeMcpServer;

  /// Confirmation message to remove an MCP server
  ///
  /// In en, this message translates to:
  /// **'Remove \"{name}\"? Its tools will no longer be available.'**
  String removeMcpServerConfirm(String name);

  /// Label for MCP transport type selector
  ///
  /// In en, this message translates to:
  /// **'Transport'**
  String get mcpTransport;

  /// Button label to test MCP server connection
  ///
  /// In en, this message translates to:
  /// **'Test Connection'**
  String get testConnection;

  /// Label for MCP server name field
  ///
  /// In en, this message translates to:
  /// **'Server name'**
  String get mcpServerNameLabel;

  /// Hint for MCP server name field
  ///
  /// In en, this message translates to:
  /// **'e.g. GitHub, Notion, My DB'**
  String get mcpServerNameHint;

  /// Label for MCP server URL field
  ///
  /// In en, this message translates to:
  /// **'Server URL'**
  String get mcpServerUrlLabel;

  /// Label for MCP bearer token field
  ///
  /// In en, this message translates to:
  /// **'Bearer token (optional)'**
  String get mcpBearerTokenLabel;

  /// Hint for MCP bearer token field
  ///
  /// In en, this message translates to:
  /// **'Leave blank if no auth required'**
  String get mcpBearerTokenHint;

  /// Label for MCP stdio command field
  ///
  /// In en, this message translates to:
  /// **'Command'**
  String get mcpCommandLabel;

  /// Label for MCP stdio arguments field
  ///
  /// In en, this message translates to:
  /// **'Arguments (space-separated)'**
  String get mcpArgumentsLabel;

  /// Label for MCP stdio env vars field
  ///
  /// In en, this message translates to:
  /// **'Environment variables (KEY=VALUE, one per line)'**
  String get mcpEnvVarsLabel;

  /// Warning shown when stdio is selected on iOS
  ///
  /// In en, this message translates to:
  /// **'stdio is not available on iOS. Use HTTP or SSE instead.'**
  String get mcpStdioNotOnIos;

  /// Generic connected status label
  ///
  /// In en, this message translates to:
  /// **'Connected'**
  String get connectedStatus;

  /// MCP server connecting status
  ///
  /// In en, this message translates to:
  /// **'Connecting...'**
  String get mcpConnecting;

  /// MCP server connection error status
  ///
  /// In en, this message translates to:
  /// **'Connection error'**
  String get mcpConnectionError;

  /// MCP server disconnected status
  ///
  /// In en, this message translates to:
  /// **'Disconnected'**
  String get mcpDisconnected;

  /// Number of tools discovered on an MCP server
  ///
  /// In en, this message translates to:
  /// **'{count} tools'**
  String mcpToolsCount(int count);

  /// MCP test connection success with tools
  ///
  /// In en, this message translates to:
  /// **'OK — {count} tools discovered'**
  String mcpTestOkTools(int count);

  /// MCP test connection success with no tools
  ///
  /// In en, this message translates to:
  /// **'OK — Connected (0 tools)'**
  String get mcpTestOkNoTools;

  /// MCP test connection failure message
  ///
  /// In en, this message translates to:
  /// **'Connection failed. Check server URL/token.'**
  String get mcpTestFailed;

  /// Button label to add an MCP server in the editor
  ///
  /// In en, this message translates to:
  /// **'Add server'**
  String get mcpAddServer;

  /// Button label to save MCP server changes
  ///
  /// In en, this message translates to:
  /// **'Save changes'**
  String get mcpSaveChanges;

  /// Validation error when URL is empty
  ///
  /// In en, this message translates to:
  /// **'URL is required'**
  String get urlIsRequired;

  /// Validation error when URL is invalid
  ///
  /// In en, this message translates to:
  /// **'Enter a valid URL'**
  String get enterValidUrl;

  /// Validation error when stdio command is empty
  ///
  /// In en, this message translates to:
  /// **'Command is required'**
  String get commandIsRequired;

  /// Snackbar when a skill is removed
  ///
  /// In en, this message translates to:
  /// **'Skill \"{name}\" removed'**
  String skillRemoved(String name);

  /// Hint text for file content editor
  ///
  /// In en, this message translates to:
  /// **'Edit file content...'**
  String get editFileContentHint;

  /// Subtitle on WhatsApp toggle in channels page
  ///
  /// In en, this message translates to:
  /// **'Pair your personal WhatsApp account with a QR code'**
  String get whatsAppPairSubtitle;

  /// Info text on WhatsApp pairing during onboarding
  ///
  /// In en, this message translates to:
  /// **'Pairing is optional. You can finish onboarding now and complete the link later.'**
  String get whatsAppPairingOptional;

  /// Idle description in WhatsApp pairing card
  ///
  /// In en, this message translates to:
  /// **'Enable WhatsApp to start linking this device.'**
  String get whatsAppEnableToLink;

  /// Connected description in onboarding WhatsApp pairing card
  ///
  /// In en, this message translates to:
  /// **'WhatsApp is linked. FlutterClaw will be able to respond after onboarding.'**
  String get whatsAppLinkedOnboarding;

  /// Button to cancel WhatsApp linking
  ///
  /// In en, this message translates to:
  /// **'Cancel Link'**
  String get cancelLink;

  /// OpenRouter model search field label
  ///
  /// In en, this message translates to:
  /// **'Search models'**
  String get searchModels;

  /// Empty state when OpenRouter model search has no results
  ///
  /// In en, this message translates to:
  /// **'No models match your search'**
  String get noModelsFound;

  /// Hint below empty search results
  ///
  /// In en, this message translates to:
  /// **'You can use the search text as a custom model ID'**
  String get useCustomIdHint;

  /// Button to use custom model ID from search text
  ///
  /// In en, this message translates to:
  /// **'Use model'**
  String get useModelId;

  /// Suffix for model count e.g. '356 models available'
  ///
  /// In en, this message translates to:
  /// **'models available'**
  String get modelsAvailable;

  /// Banner title when a model is no longer available
  ///
  /// In en, this message translates to:
  /// **'Model unavailable'**
  String get modelUnavailableTitle;

  /// Banner message when model fails with not found
  ///
  /// In en, this message translates to:
  /// **'{model} is no longer available. Change your model in Settings.'**
  String modelUnavailableMessage(String model);

  /// Action button on model unavailable banner
  ///
  /// In en, this message translates to:
  /// **'Change model'**
  String get changeModel;

  /// Label field for named credentials
  ///
  /// In en, this message translates to:
  /// **'Label (optional)'**
  String get credentialLabel;

  /// Hint for credential label field
  ///
  /// In en, this message translates to:
  /// **'e.g. work, personal'**
  String get credentialLabelHint;

  /// Dropdown label for choosing which credential to use
  ///
  /// In en, this message translates to:
  /// **'Select API key'**
  String get selectCredential;

  /// Shown when channel credential validation fails
  ///
  /// In en, this message translates to:
  /// **'Validation failed: {error}'**
  String tokenValidationFailed(String error);

  /// Button to save config despite failed validation
  ///
  /// In en, this message translates to:
  /// **'Save anyway'**
  String get saveAnyway;

  /// Snackbar after disconnecting a channel
  ///
  /// In en, this message translates to:
  /// **'Channel disconnected'**
  String get channelDisconnected;

  /// Snackbar when channel config saved but adapter start failed
  ///
  /// In en, this message translates to:
  /// **'Saved, but the channel failed to connect: {error}'**
  String channelConnectFailed(String error);

  /// Channel list subtitle showing last connection error
  ///
  /// In en, this message translates to:
  /// **'Error: {error}'**
  String channelErrorLabel(String error);

  /// Dialog title for new conversation confirmation
  ///
  /// In en, this message translates to:
  /// **'Start new conversation?'**
  String get newConversationTitle;

  /// Dialog body for new conversation confirmation
  ///
  /// In en, this message translates to:
  /// **'This will end the current session and start a fresh one. The previous transcript is kept on disk.'**
  String get newConversationMessage;

  /// Confirm button for new conversation dialog
  ///
  /// In en, this message translates to:
  /// **'Start new'**
  String get startNewConversation;

  /// Status shown while a failed LLM request is retried
  ///
  /// In en, this message translates to:
  /// **'Retrying...'**
  String get retryingRequest;

  /// Snackbar/notice when auto-compaction ran
  ///
  /// In en, this message translates to:
  /// **'Conversation compacted to free up context'**
  String get contextCompacted;

  /// Snackbar when manual compaction fails (e.g. not enough history)
  ///
  /// In en, this message translates to:
  /// **'Could not compact this conversation'**
  String get compactionFailed;

  /// Channel allowlist section title
  ///
  /// In en, this message translates to:
  /// **'Allowed users'**
  String get allowedUsersTitle;

  /// Warning shown when a channel allowlist is empty (open access)
  ///
  /// In en, this message translates to:
  /// **'Allowlist is empty — anyone who messages this bot can talk to the agent.'**
  String get allowlistEmptyWarning;

  /// Hint for the allowlist add field
  ///
  /// In en, this message translates to:
  /// **'User ID or phone number'**
  String get allowFromAddHint;

  /// LLM error: HTTP 413
  ///
  /// In en, this message translates to:
  /// **'The request is too large for the provider (HTTP 413, \"Payload Too Large\"). This usually happens with very long history, images or base64 attachments. Try a new conversation, send fewer attachments or shorten the context.'**
  String get llmErrorPayloadTooLarge;

  /// LLM error title: HTTP 413
  ///
  /// In en, this message translates to:
  /// **'Request too large'**
  String get llmErrorPayloadTooLargeTitle;

  /// CTA label for provider error docs
  ///
  /// In en, this message translates to:
  /// **'View error documentation'**
  String get llmErrorViewDocs;

  /// LLM error: OpenRouter data policy
  ///
  /// In en, this message translates to:
  /// **'OpenRouter has no endpoints available for this model under your account\'s data and privacy policy. Open https://openrouter.ai/settings/privacy in a browser (sign in), review which providers and data types you allow, save the changes and try again. You can also pick another model.'**
  String get llmErrorOpenRouterPrivacy;

  /// LLM error title: OpenRouter data policy
  ///
  /// In en, this message translates to:
  /// **'Data policy (OpenRouter)'**
  String get llmErrorOpenRouterPrivacyTitle;

  /// CTA label for OpenRouter privacy settings
  ///
  /// In en, this message translates to:
  /// **'Open privacy settings'**
  String get llmErrorOpenPrivacySettings;

  /// LLM error: HTTP 401
  ///
  /// In en, this message translates to:
  /// **'The API key is invalid or missing. Check your configuration in Settings > Providers and models.'**
  String get llmError401;

  /// LLM error: HTTP 402
  ///
  /// In en, this message translates to:
  /// **'Your account has insufficient balance or requires a paid plan to use this model. Check your plan on the provider\'s site.'**
  String get llmError402;

  /// LLM error: HTTP 403
  ///
  /// In en, this message translates to:
  /// **'You don\'t have permission to access this model. You may need to enable it in your provider account.'**
  String get llmError403;

  /// LLM error: HTTP 404
  ///
  /// In en, this message translates to:
  /// **'The requested model was not found. Verify the model name is correct in Settings.'**
  String get llmError404;

  /// LLM error: HTTP 413 short
  ///
  /// In en, this message translates to:
  /// **'The request exceeds the maximum allowed size (HTTP 413). Reduce the history, attachments or images in the message.'**
  String get llmError413;

  /// LLM error: HTTP 429
  ///
  /// In en, this message translates to:
  /// **'Too many requests. The provider has temporarily limited your access. Wait a moment and try again.'**
  String get llmError429;

  /// LLM error: HTTP 500
  ///
  /// In en, this message translates to:
  /// **'The provider\'s server had an internal error. Try again in a few minutes.'**
  String get llmError500;

  /// LLM error: HTTP 502/503
  ///
  /// In en, this message translates to:
  /// **'The provider\'s service is unavailable right now. Try again in a few minutes.'**
  String get llmError503;

  /// LLM error: HTTP 529
  ///
  /// In en, this message translates to:
  /// **'The provider is overloaded. Try again in a few minutes.'**
  String get llmError529;

  /// LLM error: HTTP 400
  ///
  /// In en, this message translates to:
  /// **'The provider rejected the request (400): {raw}'**
  String llmError400(String raw);

  /// LLM error: network failure
  ///
  /// In en, this message translates to:
  /// **'Could not connect to the provider. Check your internet connection.'**
  String get llmErrorNetwork;

  /// LLM error: timeout
  ///
  /// In en, this message translates to:
  /// **'The request took too long and timed out. Try again.'**
  String get llmErrorTimeout;

  /// LLM error: generic with status code
  ///
  /// In en, this message translates to:
  /// **'The provider responded with an error ({statusCode}): {raw}'**
  String llmErrorWithStatus(int statusCode, String raw);

  /// LLM error: unknown
  ///
  /// In en, this message translates to:
  /// **'An error occurred while communicating with the provider. Try again.'**
  String get llmErrorUnknown;

  /// Button to fetch available models from the provider API
  ///
  /// In en, this message translates to:
  /// **'Discover models'**
  String get discoverModels;

  /// Tooltip for refreshing cached model list
  ///
  /// In en, this message translates to:
  /// **'Refresh model list'**
  String get refreshModels;

  /// Warning when added model ID is not in the discovered list
  ///
  /// In en, this message translates to:
  /// **'This model was not found in the provider\'s model list. It may still work if the ID is correct.'**
  String get modelNotInProviderList;

  /// Channel saved but adapter not connected
  ///
  /// In en, this message translates to:
  /// **'Saved — not connected'**
  String get savedNotConnectedStatus;

  /// Subtitle when channel is saved but not connected
  ///
  /// In en, this message translates to:
  /// **'Open settings and retry connection'**
  String get savedNotConnectedHint;

  /// Plain-language gateway description for onboarding
  ///
  /// In en, this message translates to:
  /// **'Runs privately on your device'**
  String get gatewayRunsLocally;

  /// Link from Channels tab to Gateway settings
  ///
  /// In en, this message translates to:
  /// **'Gateway settings'**
  String get gatewaySettingsLink;

  /// Settings tile title for MCP servers
  ///
  /// In en, this message translates to:
  /// **'External tools (MCP)'**
  String get mcpServersTitle;

  /// MCP settings subtitle when none configured
  ///
  /// In en, this message translates to:
  /// **'Connect external tools and services'**
  String get mcpServersSubtitleEmpty;

  /// MCP settings subtitle when servers exist
  ///
  /// In en, this message translates to:
  /// **'{enabled} of {total} active'**
  String mcpServersSubtitleActive(int enabled, int total);

  /// Security settings subtitle when checks enabled
  ///
  /// In en, this message translates to:
  /// **'Security checks active'**
  String get securityChecksActive;

  /// Security settings subtitle when unsafe mode on
  ///
  /// In en, this message translates to:
  /// **'Security checks disabled'**
  String get securityChecksDisabled;

  /// Expansion tile for multi-key rotation per provider
  ///
  /// In en, this message translates to:
  /// **'Key rotation (advanced)'**
  String get keyRotationAdvanced;

  /// Clarifies partial tool policy coverage
  ///
  /// In en, this message translates to:
  /// **'These toggles cover privacy-sensitive tools. Other tools are managed automatically or via External tools (MCP).'**
  String get toolPoliciesOtherToolsNote;

  /// Link from tool policies to MCP settings
  ///
  /// In en, this message translates to:
  /// **'Manage external tools'**
  String get toolPoliciesMcpLink;

  /// Health banner on provider tile
  ///
  /// In en, this message translates to:
  /// **'API key invalid — tap to fix'**
  String get providerKeyInvalidTapToFix;

  /// Generic chat label in session titles
  ///
  /// In en, this message translates to:
  /// **'Chat'**
  String get sessionChatLabel;

  /// Raw session key shown as detail
  ///
  /// In en, this message translates to:
  /// **'Session ID: {key}'**
  String sessionDetailKey(String key);

  /// Combined agent/session picker title
  ///
  /// In en, this message translates to:
  /// **'Switch agent or session'**
  String get switchAgentOrSession;

  /// Section header in combined picker
  ///
  /// In en, this message translates to:
  /// **'Agents'**
  String get agentsSection;

  /// LLM error title for HTTP 402
  ///
  /// In en, this message translates to:
  /// **'No balance'**
  String get errorNoBalance;

  /// LLM error title for HTTP 403
  ///
  /// In en, this message translates to:
  /// **'Access denied'**
  String get errorAccessDenied;

  /// LLM error title for HTTP 404
  ///
  /// In en, this message translates to:
  /// **'Model not found'**
  String get errorModelNotFound;

  /// LLM error title for HTTP 429
  ///
  /// In en, this message translates to:
  /// **'Rate limit reached'**
  String get errorRateLimitReached;

  /// LLM error title for HTTP 5xx
  ///
  /// In en, this message translates to:
  /// **'Service unavailable'**
  String get errorServiceUnavailable;

  /// Generic LLM connection error title
  ///
  /// In en, this message translates to:
  /// **'Connection error'**
  String get errorConnection;

  /// Auth profile cooldown status
  ///
  /// In en, this message translates to:
  /// **'Cooling down ({reason})'**
  String credentialsCoolingDown(String reason);

  /// Auth profile error count
  ///
  /// In en, this message translates to:
  /// **'{count} error(s)'**
  String credentialsErrorCount(int count);

  /// WhatsApp validation when not linked
  ///
  /// In en, this message translates to:
  /// **'Not connected — scan QR to link'**
  String get whatsappNotConnected;

  /// Health banner on channel tile
  ///
  /// In en, this message translates to:
  /// **'Connection issue — tap to fix'**
  String get channelHealthIssue;

  /// Hint on add provider screen
  ///
  /// In en, this message translates to:
  /// **'Test connection before saving'**
  String get testConnectionFirst;

  /// Progress label while downloading skill from ClawHub
  ///
  /// In en, this message translates to:
  /// **'Downloading skill...'**
  String get downloadingSkill;

  /// Progress label while running LLM compatibility check
  ///
  /// In en, this message translates to:
  /// **'Checking compatibility...'**
  String get checkingCompatibility;
}

class _AppLocalizationsDelegate
    extends LocalizationsDelegate<AppLocalizations> {
  const _AppLocalizationsDelegate();

  @override
  Future<AppLocalizations> load(Locale locale) {
    return SynchronousFuture<AppLocalizations>(lookupAppLocalizations(locale));
  }

  @override
  bool isSupported(Locale locale) => <String>[
    'ar',
    'cs',
    'de',
    'en',
    'es',
    'fr',
    'hi',
    'id',
    'it',
    'ja',
    'ko',
    'nl',
    'pl',
    'pt',
    'ru',
    'th',
    'tr',
    'uk',
    'vi',
    'zh',
  ].contains(locale.languageCode);

  @override
  bool shouldReload(_AppLocalizationsDelegate old) => false;
}

AppLocalizations lookupAppLocalizations(Locale locale) {
  // Lookup logic when only language code is specified.
  switch (locale.languageCode) {
    case 'ar':
      return AppLocalizationsAr();
    case 'cs':
      return AppLocalizationsCs();
    case 'de':
      return AppLocalizationsDe();
    case 'en':
      return AppLocalizationsEn();
    case 'es':
      return AppLocalizationsEs();
    case 'fr':
      return AppLocalizationsFr();
    case 'hi':
      return AppLocalizationsHi();
    case 'id':
      return AppLocalizationsId();
    case 'it':
      return AppLocalizationsIt();
    case 'ja':
      return AppLocalizationsJa();
    case 'ko':
      return AppLocalizationsKo();
    case 'nl':
      return AppLocalizationsNl();
    case 'pl':
      return AppLocalizationsPl();
    case 'pt':
      return AppLocalizationsPt();
    case 'ru':
      return AppLocalizationsRu();
    case 'th':
      return AppLocalizationsTh();
    case 'tr':
      return AppLocalizationsTr();
    case 'uk':
      return AppLocalizationsUk();
    case 'vi':
      return AppLocalizationsVi();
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
