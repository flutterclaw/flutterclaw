import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show PhoneModel;
import 'package:meta/meta.dart';

import 'tool.dart';

/// What the runtime needs from the platform it runs on.
///
/// The runtime lives in its own isolate and has no access to Flutter plugins.
/// In the app these calls cross to the main isolate; in the headless gateway
/// and in tests they are plain Dart.
abstract interface class HostServices {
  SecretStore get secrets;

  /// Tools implemented with platform APIs: calendar, contacts, camera…
  HostToolProvider get tools;

  /// The Linux sandbox. Null where there is none, as on iOS.
  ShellExecutor? get shell;
  WorkLeases get leases;
  WakeScheduler get wakes;
  PlaceWatcher get places;
  HostNotifier get notifier;

  /// Latest known state of the phone. Reading it costs nothing.
  DeviceStatus get status;

  /// What people read, in the language of the user. Reading it costs nothing, so
  /// ask each time.
  Phrases get phrases;

  /// Writes down what is said in the sound file at [path] with the recognition
  /// of the phone, which must not send it anywhere the user did not agree to.
  /// Null when the phone cannot do that, or not for this file, and when [cancel]
  /// fires.
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  });

  /// The picture in the file at [path] as a JPEG for a model: upright, and with
  /// [maxSide] pixels at most on its longer side. Of a moving one it is the
  /// first picture. Null when the phone cannot read it, and when [cancel] fires.
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  });

  /// The voice of the phone writing into files, null where there is none.
  SpeechSynthesis? get speechSynthesis;

  /// The models that work on the phone itself. What it says about them is news
  /// like that of [status].
  PhoneModel get phoneModel;

  /// Emits when [status], [phrases] or the models of [phoneModel] change. Broadcast, like every stream here: several
  /// parts of the runtime listen.
  Stream<DeviceStatus> get statusChanges;
}

/// What is said aloud, as sound that can be kept or sent.
abstract interface class SpeechSynthesis {
  /// [text], as a model writes it, spoken: AAC in an MPEG-4 file. Code and the
  /// signs of formatting are left out. Null when there was nothing to say, the
  /// phone could not, or [cancel] fired.
  ///
  /// With [prefersOpus] it is Opus in an Ogg file where the phone can write one,
  /// which some messengers need to show a voice message. [isOgg] tells which
  /// it became.
  Future<List<int>?> synthesize(
    String text, {
    String? language,
    bool prefersOpus = false,
    CancelToken? cancel,
  });
}

/// Whether [sound] is an Ogg file.
bool isOgg(List<int> sound) =>
    sound.length > 4 &&
    sound[0] == 0x4f &&
    sound[1] == 0x67 &&
    sound[2] == 0x67 &&
    sound[3] == 0x53;

/// Keychain or Keystore.
abstract interface class SecretStore {
  Future<String?> read(String name);

  Future<void> write(String name, String value);

  Future<void> delete(String name);
}

/// Runs the tools the platform side registered.
abstract interface class HostToolProvider {
  /// Tools that exist on this phone and OS version, whether or not their
  /// permission has been granted.
  List<HostTool> get tools;

  /// Emits when [tools] or their availability change.
  Stream<void> get changes;

  Future<ToolResult> run(HostToolCall call);

  /// Says what [call] would do, with what the phone knows about it: the title of
  /// the event that is deleted, the name behind a number.
  ///
  /// Asked only when the user is about to decide about the call, or when an
  /// earlier answer of theirs may cover it. Changes nothing and asks for no
  /// permission. The runtime waits a few seconds, cancels the call's token and
  /// shows the arguments instead; it does the same after an exception.
  ///
  /// Where the phone knows already that the call can do nothing now, it says so
  /// with [ToolActionSummary.obstacle].
  ///
  /// Text that was looked up belongs to strangers. It stands on one line or is
  /// moved in, so that it cannot look like a line of the app. The scope is made
  /// of what the call names, such as the number and not the name found for it,
  /// and is null where a lasting permission would be careless.
  Future<ToolActionSummary> describe(HostToolCall call);

  /// Called once for every turn that ran one of these tools, however the turn
  /// ended. What was lent for one turn, such as the control of the screen, ends
  /// here.
  Future<void> turnEnded(String turnId);

  /// Called when a runtime begins to use the tools. The one before may have died
  /// in the middle of a turn, and then nobody has said that the turn or a
  /// question is over: whatever is still open ends here.
  Future<void> beginAnew();

  /// Whom an agent could pass itself off as in the apps it operates on the
  /// screen now, or has just operated. It is known before the agent can do
  /// anything there.
  ScreenReach get screenReach;

  /// Emits when [screenReach] changes.
  Stream<ScreenReach> get screenReaches;

  /// Tells the phone that the user is being asked something, and later that
  /// nothing is asked any more. No tool of [screenToolset] runs in between.
  Future<void> userAsked({required bool isWaiting});
}

/// The toolset of host tools that operate other apps on the screen.
const String screenToolset = 'screen';

/// What an agent that operates apps on the screen could do as the user, each
/// with all of what is before it.
enum ScreenReach {
  /// It operates none, or none in which somebody can answer the agents.
  nobody,

  /// Write in the messengers of the user.
  chats,

  /// Act on this phone as a program the user signed in with, such as a browser,
  /// and prepare there what goes on by itself.
  programs,
}

@immutable
final class HostTool {
  const HostTool({
    required this.descriptor,
    this.isAvailable = true,
    this.unavailableReason,
    this.actionRisks = const {},
    this.actions = const {},
    this.isOwnerOnly = false,
    this.setsReminders = false,
    this.addressArgument,
    this.pageTextArgument,
    this.download,
    this.note,
    this.namingAction,
    this.askedEachTime = const {},
    this.mayBeDecidedOnPhone = const {},
    this.wordsOfUser,
    this.recipients = const {},
  });

  /// Its risk is that of the worst call.
  final ToolDescriptor descriptor;

  /// For a tool with an argument `action`, the risk of a call by the value of
  /// that argument: reading a calendar is not changing it. A value that is
  /// missing here has the risk of the [descriptor].
  final Map<String, ToolRisk> actionRisks;

  /// What else depends on the argument `action`, in the same way.
  final Map<String, HostAction> actions;

  /// Whether the tool is about the owner alone. People the owner lets write to
  /// the agent do not get it, whatever its risk is.
  final bool isOwnerOnly;

  /// Whether the tool keeps the reminders of the phone. What the owner sets from
  /// their chat in a messenger then comes there too, which the runtime does: see
  /// [HostToolCall.messenger].
  ///
  /// [ToolResult.data] of a call that set one has it as `reminder`, a call that
  /// lists them has them as `reminders`: `id`, `title`, `message`, `comes_at`,
  /// `silent`, and for one that repeats `time` and `weekdays`, such as `09:00` and
  /// `mon`. The model reads the same. A call with the `action` `cancel` names the `id` and
  /// the `title`.
  final bool setsReminders;

  /// The argument with the web address the tool loads, if it does that. The
  /// server gets all of it, so the agent may not put anything into it unasked
  /// after it read text of strangers.
  final String? addressArgument;

  /// In the same way the argument with words that go to the web page that is
  /// open. The site is then what [HostToolProvider.describe] names in its facts.
  final String? pageTextArgument;

  /// For a tool that works with a file of the workspace: the argument that can
  /// give its address on the web instead, and the argument that gets the path.
  /// The runtime downloads it before the call, by the rules of its web tools,
  /// so that no tool of the platform reaches the web by itself.
  final ({String address, String path})? download;
  final bool isAvailable;
  final String? unavailableReason;

  /// What the agent has to know about the tool from the start, in one line of
  /// its prompt: what it is for, or how the user can switch on what is missing.
  /// Also shown for a tool that is not available.
  final String? note;

  /// For a tool that uses things the user allows by name, the action that names
  /// them. The [ToolActionSummary.grants] of such a call are scopes that begin
  /// with this word.
  ///
  /// A routine may use such a tool only with what the user has named for it, or
  /// for good, whatever else is allowed. In a chat of its owner the tool may
  /// ask even about spending.
  final String? namingAction;

  /// The actions that are asked about each time, whatever mode or rule there is.
  final Set<String> askedEachTime;

  /// The actions whose card may say [ToolActionSummary.isDecidedOnPhone]. Such a
  /// call is always looked up before it runs.
  final Set<String> mayBeDecidedOnPhone;

  /// For an action that uses something the user wrote and the model must not
  /// repeat, such as a password. The runtime finds the words of the user behind
  /// those in the argument `after`, up to those in `before`, and hands them over
  /// in the argument `into`. They are in no call that is stored, shown or logged.
  final ({String action, String after, String before, String into})?
  wordsOfUser;

  /// Which argument says who gets what a call sends, by the argument `action`, or
  /// under `''` for a tool without one. A permission of a routine goes on for
  /// such a call after the routine has read text of others, as long as the user
  /// has chosen who that is. Where nothing is said here it ends.
  final Map<String, HostRecipient> recipients;
}

/// Who gets what a call of a [HostTool] sends, and what counts as chosen by the
/// user.
@immutable
final class HostRecipient {
  /// A web address or a link into an app. The user has written it.
  const HostRecipient.address(this.argument)
    : kind = HostRecipientKind.address,
      never = const {};

  /// A web address that is only loaded, so that nobody learns anything from it
  /// that they have not written themselves. It may come from a page as well.
  const HostRecipient.source(this.argument)
    : kind = HostRecipientKind.source,
      never = const {};

  /// The host of a site. The user has written an address there. Never one of
  /// [never], nor what is below them.
  const HostRecipient.site(this.argument, {this.never = const {}})
    : kind = HostRecipientKind.site;

  /// The name of something the user has made. It is in the task.
  const HostRecipient.name(this.argument)
    : kind = HostRecipientKind.name,
      never = const {};

  final String argument;
  final HostRecipientKind kind;
  final Set<String> never;
}

enum HostRecipientKind { address, source, site, name }

/// How one action of a [HostTool] differs from its descriptor, which describes
/// the worst one. Null means that it does not.
@immutable
final class HostAction {
  const HostAction({
    this.needsScreen,
    this.hasUntrustedOutput,
    this.isParallelSafe,
  });

  /// Whether the app must be on screen.
  final bool? needsScreen;
  final bool? hasUntrustedOutput;
  final bool? isParallelSafe;
}

@immutable
final class HostToolCall {
  const HostToolCall({
    required this.name,
    required this.arguments,
    required this.context,
    this.messenger,
  });

  final String name;
  final JsonMap arguments;
  final ToolContext context;

  /// For a tool with [HostTool.setsReminders], the name of the messenger where a
  /// reminder of this call also comes, because the owner asks from their chat
  /// there. A reminder that the phone itself may not show is then set all the
  /// same, without an `id`, and with the reason as `not_on_phone`.
  final String? messenger;
}

/// Who runs commands. Each has a home, a `/tmp` and a `/dev/shm` in the sandbox
/// that no other sees. The system itself belongs to all of them.
@immutable
final class ShellOwner {
  /// An agent of this phone.
  const ShellOwner.agent(String id) : name = 'agent:$id';

  /// Another machine that borrows this phone, with all of its agents.
  const ShellOwner.machine(String id) : name = 'machine:$id';

  /// An MCP server that is a program of this phone.
  const ShellOwner.service(String id) : name = 'service:$id';

  /// Different for an agent and a machine with the same id.
  final String name;

  @override
  bool operator ==(Object other) => other is ShellOwner && other.name == name;

  @override
  int get hashCode => name.hashCode;

  @override
  String toString() => 'ShellOwner($name)';
}

@immutable
final class ShellCommand {
  const ShellCommand({
    required this.owner,
    required this.command,
    this.workspace,
    this.workingDirectory,
    this.environment = const {},
    this.stdin,
    this.typed,
    this.timeout = const Duration(minutes: 3),
    this.isLoginShell = false,
    this.maxOutputBytes = 1 << 20,
  });

  /// Whose home and temporary files it works with. What runs in the background
  /// is found again only by its owner.
  final ShellOwner owner;

  /// Script for `bash -c`.
  final String command;

  /// Directory of the phone the command works with, as an absolute path. The
  /// command sees it at [ShellExecutor.workspacePath], and nothing else of the
  /// app. Links that lead out of it do not work in the sandbox.
  final String? workspace;

  /// Path inside the sandbox to start in. Null means the workspace, or the home
  /// directory of the sandbox when there is none.
  final String? workingDirectory;
  final Map<String, String> environment;
  final List<int>? stdin;

  /// What somebody types while it runs. It is its input after [stdin], and the
  /// input ends when the stream does. Null: the input ends at once. A shell that
  /// cannot pass it on ignores it.
  final Stream<List<int>>? typed;
  final Duration timeout;
  final bool isLoginShell;

  /// The end of the output is kept.
  final int maxOutputBytes;

  /// The same command with another source of what is [typed].
  ShellCommand typing(Stream<List<int>>? typed) => ShellCommand(
    owner: owner,
    command: command,
    workspace: workspace,
    workingDirectory: workingDirectory,
    environment: environment,
    stdin: stdin,
    typed: typed,
    timeout: timeout,
    isLoginShell: isLoginShell,
    maxOutputBytes: maxOutputBytes,
  );
}

@immutable
final class ShellResult {
  const ShellResult({
    required this.output,
    required this.exitCode,
    this.wasTruncated = false,
  });

  /// stdout and stderr interleaved, byte for byte.
  final List<int> output;

  /// 124 after a timeout and 130 after a cancellation, as in Hermes.
  final int exitCode;
  final bool wasTruncated;
}

abstract interface class ShellExecutor {
  /// Where a command finds [ShellCommand.workspace].
  static const String workspacePath = '/workspace';

  /// What the sandbox is called in [ActionFacts.runsOn].
  static const String placeName = 'sandbox';

  /// Whether commands can run now, without installing anything.
  bool get isReady;

  Future<ShellResult> run(
    ShellCommand command, {
    required CancelToken cancel,
    void Function(List<int> chunk)? onOutput,
  });

  /// Ends everything that [owner] runs, also in the background, and deletes its
  /// home and its temporary files. Can be repeated when it failed. A shell
  /// where owners have no home of their own deletes nothing.
  Future<void> forget(ShellOwner owner);
}

/// Reasons to keep the processor awake.
enum WorkKind { turn, toolProcess, transfer }

/// Permission to keep working while the screen is off.
///
/// Leases are the only path to a wake lock or an iOS background task. The
/// platform side ends them after a time limit, so a crash cannot leak one.
abstract interface class WorkLeases {
  Future<WorkLease> acquire(WorkKind kind);
}

abstract interface class WorkLease {
  /// Completes when the OS withdraws the permission early; the work must then
  /// save its state and stop.
  Future<void> get expired;

  Future<void> release();
}

/// One alarm for everything the runtime wants to do later.
abstract interface class WakeScheduler {
  /// Asks to be woken at [at], replacing the previous request. Null cancels it.
  /// The OS may wake us later, and on iOS much later, than asked.
  Future<void> schedule(DateTime? at);

  /// Emits when the process was woken, for whatever reason.
  Stream<void> get wakes;
}

/// Tells when the phone comes to a place or leaves it, also while the app is
/// closed. The system watches; the app does not follow where the phone is.
abstract interface class PlaceWatcher {
  /// Watches exactly these [places] from now on.
  Future<void> watch(List<WatchedPlace> places);

  /// What happened. It is told again, also to the next process, until it is
  /// confirmed. Being at a place already when it is first watched is no
  /// crossing.
  Stream<PlaceCrossing> get crossings;

  /// The crossing [id] is on disk and need not be told again.
  Future<void> confirm(String id);
}

/// For a computer, which stays where it is.
final class NoPlaces implements PlaceWatcher {
  const NoPlaces();

  @override
  Future<void> watch(List<WatchedPlace> places) async {}

  @override
  Stream<PlaceCrossing> get crossings => const Stream.empty();

  @override
  Future<void> confirm(String id) async {}
}

@immutable
final class WatchedPlace {
  const WatchedPlace({
    required this.id,
    required this.latitude,
    required this.longitude,
    required this.radius,
  });

  final String id;
  final double latitude;
  final double longitude;

  /// In meters.
  final double radius;

  @override
  bool operator ==(Object other) =>
      other is WatchedPlace &&
      other.id == id &&
      other.latitude == latitude &&
      other.longitude == longitude &&
      other.radius == radius;

  @override
  int get hashCode => Object.hash(id, latitude, longitude, radius);
}

@immutable
final class PlaceCrossing {
  const PlaceCrossing({
    required this.id,
    required this.placeId,
    required this.isInside,
    required this.at,
  });

  final String id;
  final String placeId;

  /// Whether the phone came. False when it left.
  final bool isInside;
  final DateTime at;
}

/// Whether places can be watched.
enum PlaceAccess {
  granted,

  /// The user has not allowed the location at all times.
  denied,

  /// This phone cannot do it.
  unsupported,
}

enum NoticeKind {
  approval,
  question,
  reply,
  failure,
  routine,

  /// A computer asks to sign in to this phone, and the owner must confirm.
  signIn,

  /// Somebody new wants to write to an agent, and the owner decides whether they
  /// may.
  sender,
}

@immutable
final class HostNotice {
  const HostNotice({
    required this.kind,
    required this.id,
    required this.agentId,
    required this.title,
    required this.body,
    this.sessionId,
    this.promptId,
  });

  final NoticeKind kind;

  /// A later notice with the same id replaces this one.
  final String id;
  final String agentId;
  final String? sessionId;
  final String? promptId;
  final String title;
  final String body;
}

abstract interface class HostNotifier {
  void show(HostNotice notice);

  void dismiss(String id);
}

enum ThermalLevel { nominal, fair, serious, critical }

/// Measured state of the phone. Unknown values are null, never guessed.
@immutable
final class DeviceStatus {
  const DeviceStatus({
    this.deviceName = '',
    this.model = '',
    this.platform = '',
    this.osVersion = '',
    this.appVersion = '',
    this.timeZone,
    this.locale,
    this.batteryPercent,
    this.isCharging,
    this.isLowPowerMode = false,
    this.thermal = ThermalLevel.nominal,
    this.isOnline = true,
    this.isMetered = false,
    this.isConstrained = false,
    this.isForeground = true,
    this.placeAccess = PlaceAccess.unsupported,
    this.isInMainlandChina = false,
  });

  final String deviceName;
  final String model;

  /// `ios` or `android`; `linux` and the like for the headless gateway.
  final String platform;
  final String osVersion;
  final String appVersion;

  /// IANA name.
  final String? timeZone;

  /// BCP 47 tag of the language the user reads.
  final String? locale;
  final int? batteryPercent;
  final bool? isCharging;
  final bool isLowPowerMode;
  final ThermalLevel thermal;
  final bool isOnline;

  /// Whether data costs something, or is to be saved.
  final bool isMetered;

  /// Whether the user wants data to be saved on the network in use: Data Saver,
  /// or Low Data Mode.
  final bool isConstrained;

  /// Whether the app is on screen.
  final bool isForeground;

  /// Whether [HostServices.places] can tell anything.
  final PlaceAccess placeAccess;

  /// Whether the region of the phone, or of the account of its app store, is
  /// mainland China. Companies without a license there are then not offered.
  final bool isInMainlandChina;
}
