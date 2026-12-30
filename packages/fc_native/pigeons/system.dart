// The process and the phone it runs on. Generate with tool/gen_pigeon.sh.
import 'package:pigeon/pigeon.dart';

@ConfigurePigeon(
  PigeonOptions(
    dartPackageName: 'fc_native',
    dartOut: 'lib/src/system.g.dart',
    kotlinOut: 'android/src/main/kotlin/ai/flutterclaw/fc_native/System.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'ai.flutterclaw.fc_native',
      errorClassName: 'NativeError',
    ),
    swiftOut: 'ios/fc_native/Sources/fc_native/System.g.swift',
    swiftOptions: SwiftOptions(errorClassName: 'NativeError'),
  ),
)
/// Facts that do not change while the process lives.
class NativeInfo {
  NativeInfo({
    required this.osVersion,
    required this.apiLevel,
    required this.manufacturer,
    required this.model,
    required this.deviceName,
    required this.isTablet,
    required this.appVersion,
    required this.buildNumber,
    required this.packageName,
    required this.hasSandbox,
    required this.hasScreenControl,
    required this.hasLiveRuns,
  });

  /// `16`, `26.1`.
  String osVersion;

  /// The SDK level on Android, the major version on iOS.
  int apiLevel;
  String manufacturer;

  /// `Pixel 9`, `iPhone17,1`.
  String model;

  /// The name the user gave the phone, or a readable model where the system
  /// does not tell.
  String deviceName;
  bool isTablet;
  String appVersion;
  String buildNumber;
  String packageName;

  /// Whether there can be a Linux sandbox, installed or not.
  bool hasSandbox;

  /// Whether other apps can be operated, allowed or not.
  bool hasScreenControl;

  /// Whether a running task can be shown as a Live Activity or Live Update.
  bool hasLiveRuns;
}

enum NativeThermal { nominal, fair, serious, critical }

enum NativeTransport { none, wifi, cellular, ethernet, other }

/// The state of the phone. What the system does not tell is null.
class NativeStatus {
  NativeStatus({
    required this.batteryPercent,
    required this.isCharging,
    required this.isLowPowerMode,
    required this.thermal,
    required this.transport,
    required this.isOnline,
    required this.isProven,
    required this.isMetered,
    required this.isConstrained,
    required this.hasVpn,
    required this.localAddresses,
    required this.timeZone,
    required this.locale,
    required this.isForeground,
  });

  int? batteryPercent;
  bool? isCharging;
  bool isLowPowerMode;
  NativeThermal thermal;

  /// Of the default network, below a VPN if there is one.
  NativeTransport transport;

  /// Whether there is a network that should lead to the internet. A page to sign
  /// in, as hotels have it, does not. Whether it works is only known by trying.
  bool isOnline;

  /// Whether the system itself got through by this network. Once it does, what
  /// waits may try again. That it does not says nothing: many networks work and
  /// let its question not pass.
  bool isProven;
  bool isMetered;

  /// Data Saver or Low Data Mode is on.
  bool isConstrained;
  bool hasVpn;

  /// Addresses other devices could reach this phone at: Wi-Fi, Ethernet and
  /// VPN, never mobile data.
  List<String> localAddresses;

  /// IANA name.
  String timeZone;

  /// BCP 47 tag.
  String locale;
  bool isForeground;
}

/// Memory, storage and uptime. Read on demand, never watched.
class NativeResources {
  NativeResources({
    required this.totalMemory,
    required this.availableMemory,
    required this.totalStorage,
    required this.freeStorage,
    required this.uptimeSeconds,
    required this.isMemoryLow,
    required this.lowMemoryLimit,
    required this.isDozing,
  });

  /// Bytes, like the three below.
  int totalMemory;
  int availableMemory;

  /// Apple allows to show the storage to the user and to decide by it, not to
  /// send it off the phone. On iOS it must not reach a remote model.
  int totalStorage;
  int freeStorage;

  /// Of the phone on Android, of this process on iOS.
  int uptimeSeconds;

  /// Whether the system is about to end apps. Always false on iOS, which only
  /// tells the app when to give some back.
  bool isMemoryLow;

  /// Below this many free bytes it does so. Null on iOS.
  int? lowMemoryLimit;

  /// Whether the phone lies around unused and Android holds back the network and
  /// the alarms of apps. Always false on iOS.
  bool isDozing;
}

enum NativeLeaseKind { turn, toolProcess, transfer }

/// A request to keep running while the app is not on screen.
class NativeLease {
  NativeLease({
    required this.id,
    required this.kind,
    required this.limitSeconds,
    required this.title,
    required this.subtitle,
    required this.isUserStarted,
  });

  String id;
  NativeLeaseKind kind;

  /// After this time the lease ends by itself, whatever Dart does.
  int limitSeconds;

  /// Shown by iOS while it lets us finish in the background.
  String title;
  String subtitle;

  /// Whether the user asked for this work with a tap just now. Only then may
  /// iOS 26 and later keep it running after the user left the app. Ignored on
  /// Android.
  bool isUserStarted;
}

/// Why the process is running or was woken.
enum NativeWakeReason {
  alarm,
  boot,
  charging,
  network,
  refresh,
  processing,

  /// Android, from time to time, see [NativeServiceUpkeep.pulseMinutes]. iOS when
  /// the app goes on after a telephone call or something else had stopped it.
  pulse,
}

/// The permanent notification of the Android service, and the Live Activity that an
/// iPhone has in its place.
class NativeServiceNotice {
  NativeServiceNotice({
    required this.title,
    required this.text,
    required this.usesMicrophone,
    this.isLasting = false,
    this.publicText,
    this.stopLabel,
    this.askLabel,
    this.talkLabel,
    this.agentId,
    this.orbColors = const [],
    this.tint,
  });

  String title;
  String text;

  /// Only during a voice conversation, and only started from the foreground.
  bool usesMicrophone;

  /// Whether it is still true when the process has ended. Android then shows it
  /// after a boot, until Dart runs.
  bool isLasting;

  /// What a lock screen that hides private things says in the place of [text].
  /// Null when there is nothing private in it.
  String? publicText;

  /// The button that ends it. Null for no such button.
  String? stopLabel;

  /// The buttons that open the app to write to [agentId] and to talk with it. Null
  /// for no such button.
  String? askLabel;
  String? talkLabel;

  /// As a launch names it. Null for the one used last.
  String? agentId;

  /// The light side, the middle and the shadow side of the agent. Empty when it is
  /// not known, or when the words are about nobody in particular.
  List<int> orbColors;
  NativeTint? tint;
}

enum NativeServiceStop { user, app, system }

/// When the Android service starts without the app being opened.
class NativeServiceTriggers {
  NativeServiceTriggers({required this.onBoot, required this.whileCharging});

  bool onBoot;
  bool whileCharging;
}

/// When the running service keeps the processor and the Wi-Fi awake.
enum NativeHold { never, whileCharging, always }

/// How the Android service stays useful while the phone lies around.
class NativeServiceUpkeep {
  NativeServiceUpkeep({required this.hold, required this.pulseMinutes});

  /// A battery that is hot ends the hold of [NativeHold.whileCharging].
  NativeHold hold;

  /// Wakes Dart about this often while the service runs or should run, and starts
  /// it again when it is gone. 0 for never. Below 9 the system waits longer.
  int pulseMinutes;
}

/// What made the service start.
enum NativeServiceStartReason {
  /// Dart asked for it, because somebody opened the app or work went on.
  app,
  boot,
  update,
  charger,

  /// A pulse found it gone.
  pulse,

  /// The system had ended the process and starts the service again.
  system,
}

/// The service that runs now.
class NativeServiceRun {
  NativeServiceRun({
    required this.startedAtMillis,
    required this.reason,
    required this.goneSinceMillis,
  });

  int startedAtMillis;
  NativeServiceStartReason reason;

  /// Until when the one before is known to have run, if it should have gone on.
  /// Null when the user or the app had ended it. The truth can be later by the
  /// length of a pulse.
  int? goneSinceMillis;
}

/// What the app itself needs the sound of an iPhone for.
enum NativeSoundUse {
  none,

  /// Music, a recording, a voice, or somebody who is listened to.
  app,

  /// A live call. It keeps the app awake by itself.
  call,
}

/// What the system does to our background work, for the availability screen.
class NativeBackgroundLimits {
  NativeBackgroundLimits({
    required this.isExemptFromBatteryOptimization,
    required this.isBackgroundRestricted,
    required this.standbyBucket,
    required this.isBackgroundRefreshOn,
  });

  bool isExemptFromBatteryOptimization;
  bool isBackgroundRestricted;

  /// `active`, `workingSet`, `frequent`, `rare` or `restricted`; null on iOS.
  String? standbyBucket;

  /// Background App Refresh on iOS; true on Android.
  bool isBackgroundRefreshOn;
}

/// Why the process ended before.
class NativeExit {
  NativeExit({
    required this.atMillis,
    required this.reason,
    required this.wasInService,
  });

  int atMillis;

  /// `user`, `crash`, `anr`, `memory`, `system`, `update` or `other`.
  String reason;
  bool wasInService;
}

enum NativeSettingsPage {
  app,
  notifications,
  battery,
  liveUpdates,
  localNetwork,

  // Android only: those of the whole phone.
  wifi,
  bluetooth,
  location,
  display,
  sound,

  /// Where a screen lock is set up.
  screenLock,

  /// Whether the app may show itself above others, and so open something while
  /// another one is in front.
  aboveOthers,
}

enum NativeLaunchKind { link, share, ask, talk, chat, inbox, routine }

/// Something outside of the app that opened it with a purpose.
class NativeLaunch {
  NativeLaunch({
    required this.kind,
    required this.uri,
    required this.text,
    required this.files,
    required this.agentId,
    required this.targetId,
  });

  NativeLaunchKind kind;
  String? uri;
  String? text;

  /// Copies in our cache. Dart deletes them after use.
  List<NativeFile> files;
  String? agentId;

  /// The chat, inbox item or routine to open.
  String? targetId;
}

class NativeFile {
  NativeFile({
    required this.path,
    required this.name,
    required this.mimeType,
    required this.size,
  });

  String path;
  String name;
  String mimeType;
  int size;
}

/// An entry of the long-press menu of the app icon and, with an agent, of the
/// share sheet.
class NativeShortcut {
  NativeShortcut({
    required this.id,
    required this.label,
    required this.kind,
    required this.agentId,
    required this.orbColors,
  });

  String id;
  String label;
  NativeLaunchKind kind;
  String? agentId;

  /// Those of the agent, see [NativeAgentEntry.orbColors]. Null shows a symbol for
  /// [kind]. iOS always does: its menu takes no pictures.
  List<int>? orbColors;
}

/// One color for light and one for dark surfaces, ARGB.
class NativeTint {
  NativeTint({required this.light, required this.dark});

  int light;
  int dark;
}

/// What the home screen widget shows.
class NativeWidgetState {
  NativeWidgetState({
    required this.title,
    required this.line,
    required this.waiting,
    required this.nextRoutine,
    required this.nextRoutineAtMillis,
    required this.askLabel,
    required this.talkLabel,
    required this.orbColors,
    required this.accent,
    required this.attention,
  });

  String title;
  String line;

  /// How many things wait for an answer.
  int waiting;
  String? nextRoutine;
  int? nextRoutineAtMillis;
  String askLabel;
  String talkLabel;

  /// Three ARGB colors of the agent that the buttons talk to.
  List<int> orbColors;
  NativeTint accent;

  /// Used while something waits for an answer, and for nothing else.
  NativeTint attention;
}

/// An agent the system may offer outside of the app: in the share sheet, in
/// Siri and in Shortcuts.
class NativeAgentEntry {
  NativeAgentEntry({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.orbColors,
  });

  String id;
  String name;

  /// Where it runs, when there is more than one machine.
  String? subtitle;

  /// Three ARGB colors.
  List<int> orbColors;
}

/// A routine that Siri and Shortcuts may run.
class NativeRoutineEntry {
  NativeRoutineEntry({
    required this.id,
    required this.name,
    required this.agentId,
  });

  String id;
  String name;
  String? agentId;
}

enum NativeRequestKind { ask, runRoutine }

/// Something the system asks for while it waits for the result, such as a
/// question to Siri.
class NativeRequest {
  NativeRequest({
    required this.id,
    required this.kind,
    required this.agentId,
    required this.routineId,
    required this.text,
    required this.secondsLeft,
  });

  String id;
  NativeRequestKind kind;

  /// Null for the agent used last.
  String? agentId;
  String? routineId;

  /// The question. Empty for a routine.
  String text;

  /// When the system stops waiting. The work may go on after that.
  int secondsLeft;
}

/// What became of a [NativeRequest] by the time it is answered.
enum NativeRequestOutcome { done, continues, failed }

/// A service announced on the local network with Bonjour.
class NativePeer {
  NativePeer({
    required this.name,
    required this.type,
    required this.host,
    required this.port,
    required this.txt,
  });

  String name;
  String type;
  String host;
  int port;
  Map<String, String> txt;
}

@HostApi()
abstract class SystemHostApi {
  /// Events that happen before Dart listens are kept and delivered first.
  Stream<SystemEvent> events();

  NativeInfo info();

  /// The country of the account of the app store, as three letters such as
  /// `CHN`. Null where the store does not say, and on Android.
  @async
  String? storeCountry();

  NativeStatus status();

  NativeResources resources();

  /// Whether a window exists. False when the service or an alarm started the
  /// process; [UiAttached] follows when the user opens the app.
  bool hasUi();

  /// The purpose the app was opened with, once. Null after it was read.
  NativeLaunch? takeLaunch();

  @async
  void acquireLease(NativeLease lease);

  /// Tells iOS, and the user, how far a lease is. Ignored on Android.
  void reportProgress(String leaseId, int done, int total, String subtitle);

  void releaseLease(String leaseId);

  /// Asks to be woken once; replaces the previous request, null cancels it. The
  /// system decides about the moment: to the minute on Android if it allows that,
  /// and on iOS hours or not at all.
  void scheduleWake(int? atMillis);

  /// On iOS this keeps the app awake behind other apps with a sound that nobody
  /// hears, and a Live Activity shows the notice. Fails with `background` when the
  /// system does not let it begin now. After that, and after [ServiceStopped] by the
  /// system, it begins by itself as soon as it may, unless [stopService] was called.
  /// [Woken] with `pulse` tells so.
  @async
  void startService(NativeServiceNotice notice);

  void updateService(NativeServiceNotice notice);

  void stopService();

  bool isServiceRunning();

  /// Whether the user has pressed *Stop*, maybe in an earlier process, and has not
  /// opened the app since.
  bool wasServiceStoppedByUser();

  void setServiceTriggers(NativeServiceTriggers triggers);

  /// Kept over the end of the process, like the triggers. Ignored on iOS.
  void setServiceUpkeep(NativeServiceUpkeep upkeep);

  /// Tells the silent sound of [startService] what else sounds in this app, so
  /// that it does not set up the audio session in between. [NativeSoundUse.none]
  /// also gives the session back to other apps. Ignored on Android.
  void setSoundUse(NativeSoundUse use);

  /// Null while no service runs.
  NativeServiceRun? serviceRun();

  NativeBackgroundLimits backgroundLimits();

  /// Asks the user to leave the app out of the battery optimization: with a direct
  /// question where the build may ask it, otherwise with the page of the settings
  /// that has the switch. Fails with `unsupported` on iOS.
  void askForBatteryExemption();

  /// How the process before this one ended. Null on iOS and before Android 11, which
  /// do not tell, and after an installation.
  NativeExit? lastExit();

  /// Fails with `unsupported` where the system has no such page.
  void openSettings(NativeSettingsPage page);

  /// Whether [clipboardFiles] would find something. Reads only what kinds of things
  /// were copied, so that no system asks the user or shows a notice.
  bool hasClipboardFiles();

  /// Copies the pictures and files on the clipboard to [directory]. Empty when the
  /// user has copied a text, even one with pictures in it: what comes first is what
  /// was copied. iOS asks the user when another app has put them there. Fails with
  /// `notFound` when none can be read, also because the user said no, with `tooLarge`
  /// for more than the app takes, and with `background` while the app is not on the
  /// screen.
  @async
  List<NativeFile> clipboardFiles(String directory);

  /// Puts [text] on the clipboard. With [isSecret], as for a key, Android does not
  /// show it in the preview and tells keyboards not to keep it (Android 13 and
  /// later know this), and iOS keeps it on this device and forgets it after ten
  /// minutes.
  void copyText(String text, bool isSecret);

  /// Keeps the screen on during a voice conversation or while a code is shown.
  void setKeepAwake(bool on);

  /// Turns the light of the screen down, for a page that stays on for hours. The
  /// brightness the user had is back after `false`, and while the app is not in
  /// front.
  void setScreenDimmed(bool on);

  /// Hides the window from screenshots and from the list of recent apps while
  /// it shows a secret. iOS only covers the picture in the app switcher.
  void setPrivateScreen(bool on);

  void setShortcuts(List<NativeShortcut> shortcuts);

  void updateWidget(NativeWidgetState state);

  /// Replaces what the share sheet, Siri and Shortcuts can offer; the first
  /// agent is the default. iOS only, Android takes agents from [setShortcuts].
  void setDirectory(
    List<NativeAgentEntry> agents,
    List<NativeRoutineEntry> routines,
  );

  /// Answers a [Requested] with a text the system shows or reads aloud. Ignored
  /// when the system stopped waiting.
  void answerRequest(String id, NativeRequestOutcome outcome, String text);

  /// Reports peers of [type], such as `_openclaw-gw._tcp`, as events.
  void startDiscovery(String type);

  void stopDiscovery(String type);

  /// Announces our own gateway; replaces the previous announcement.
  void announce(String type, String name, int port, Map<String, String> txt);

  void stopAnnouncing();
}

sealed class SystemEvent {}

class StatusChanged extends SystemEvent {
  StatusChanged(this.status);

  NativeStatus status;
}

class UiAttached extends SystemEvent {
  UiAttached(this.isAttached);

  bool isAttached;
}

/// The system took the permission back; the work must stop within seconds.
class LeaseExpired extends SystemEvent {
  LeaseExpired(this.leaseId);

  String leaseId;
}

class Woken extends SystemEvent {
  Woken(this.reason);

  NativeWakeReason reason;
}

class ServiceStopped extends SystemEvent {
  ServiceStopped(this.by);

  NativeServiceStop by;
}

class Launched extends SystemEvent {
  Launched(this.launch);

  NativeLaunch launch;
}

/// Must be answered with [SystemHostApi.answerRequest]. iOS only.
class Requested extends SystemEvent {
  Requested(this.request);

  NativeRequest request;
}

/// The system is short of memory; caches should go.
class MemoryLow extends SystemEvent {
  MemoryLow(this.isCritical);

  bool isCritical;
}

class PeerFound extends SystemEvent {
  PeerFound(this.peer);

  NativePeer peer;
}

class PeerLost extends SystemEvent {
  PeerLost(this.name, this.type);

  String name;
  String type;
}

/// The user does not let the app use the local network, so nothing of [type] can
/// be found. The settings page of the app has the switch.
class DiscoveryDenied extends SystemEvent {
  DiscoveryDenied(this.type);

  String type;
}
