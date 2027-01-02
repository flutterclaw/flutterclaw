import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';

import 'agent.dart';
import 'catalog.dart';
import 'channel.dart';
import 'chat_reminder.dart';
import 'cron.dart';
import 'mail.dart';
import 'mcp_server.dart';
import 'principal.dart';
import 'prompt.dart';
import 'service_sign_in.dart';
import 'tool.dart';

abstract interface class ModelService {
  List<ProviderView> get providers;

  /// Null until the user connected a provider.
  ModelRef? get defaultModel;

  /// The models the user chose to take over when another one does not answer.
  /// Empty means that none ever does. Null while the user has not decided.
  List<ModelRef>? get defaultFallbacks;

  /// Makes [model] the default. Without [fallbacks], those stay as they are.
  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks});

  /// Changes [defaultFallbacks].
  Future<void> setFallbacks(List<ModelRef>? fallbacks);

  /// Model an agent uses, after applying the defaults.
  ModelRef? modelOf(AgentProfile agent);

  /// What answers in place of [model] when that does not, in this order: the
  /// models the user chose for [agent], or else for all agents. While the user
  /// has decided nothing, these are the other connected accounts, each with one
  /// model whose context window holds [tokens].
  List<ModelRef> standInsOf(
    AgentProfile agent,
    ModelRef model, {
    int tokens = 0,
  });

  ModelInfo info(ModelRef ref);

  /// Models of a provider. [refresh] asks the provider; otherwise the answer
  /// comes from the catalog and the last refresh.
  Future<List<ModelInfo>> modelsOf(String providerId, {bool refresh = false});

  /// Ids of the connected providers that can do [task]. The first one does it
  /// while the settings leave the choice to the agent.
  List<String> providersFor(MediaTask task);

  /// The models that do [task] now, in the order in which they are tried: the one
  /// of the settings, or one of each connected provider. Empty when none can.
  List<MediaModel> mediaModelsFor(MediaTask task);

  /// The models of the connected provider [providerId] for [task], best first.
  /// None for a sign-in that does not cover it.
  List<MediaModel> mediaModelsOf(String providerId, MediaTask task);

  /// Whether [providerId] itself has a model for pictures or recordings, whatever
  /// the settings name.
  bool hasMediaModels(String providerId);

  /// Ids of the user's own servers that are tried after those of [providersFor],
  /// although nobody knows whether they can do [task].
  List<String> serversFor(MediaTask task);

  /// Checks a key against the provider and stores it in the keychain. Throws an
  /// `LlmException` when the provider rejects it. Without [apiKey], what is
  /// stored for the same server is checked and stays.
  ///
  /// The key takes the place of what was stored before, unless [place] says
  /// otherwise.
  ///
  /// With another [baseUrl], a server the user added keeps its id, and with it
  /// its settings and the agents that use it. Its key does not follow: a key
  /// belongs to the host and port it was given for. What else a provider needs,
  /// such as the region of Bedrock, is set in the configuration before, under
  /// `providers.<id>`.
  Future<ProviderView> connect(
    String providerId, {
    String? apiKey,
    Uri? baseUrl,
    String? name,
    KeyPlace place = KeyPlace.only,
  });

  /// Deletes one of `ProviderView.keys`. The last one of a provider that needs
  /// one is refused: that is what [disconnect] is for.
  Future<ProviderView> removeKey(String providerId, String keyId);

  /// Gives one of `ProviderView.keys` a [name], where an empty one takes it
  /// away, or stops using it for a while with [isPaused]. The last one in use of
  /// a provider that needs one cannot be paused.
  Future<ProviderView> changeKey(
    String providerId,
    String keyId, {
    String? name,
    bool? isPaused,
  });

  /// Asks the provider whether the stored key or sign-in works now. Throws the
  /// `LlmException` when it does not; [providers] shows it as `problem` then.
  ///
  /// Mostly this reads the list of models or the state of the key, which costs
  /// nothing but cannot tell an empty balance: a `problem` with the bill stays.
  /// Nous Portal, Ollama Cloud and Bedrock show that list to everybody, so they
  /// are asked for an answer of at most 16 tokens.
  Future<ProviderView> check(String providerId);

  Future<ProviderLogin> startLogin(String providerId);

  /// Completes when the user finished in the browser. The account takes the place
  /// of what was stored before. For logins without a
  /// `redirectScheme`, call it as soon as the browser is open and keep the app
  /// alive meanwhile: the browser returns to an address on this phone that is
  /// served only then.
  ///
  /// [redirect] is the address the browser ended at. Give it for a login with a
  /// `redirectScheme`, or when the user copies it because the browser did not
  /// find the way back. A call that waits already then ends with the same
  /// account. An address of something else throws, and the login goes on.
  Future<ProviderView> finishLogin(String loginId, {Uri? redirect});

  Future<void> cancelLogin(String loginId);

  Future<void> disconnect(String providerId);
}

abstract interface class CronService {
  List<CronJob> jobs({String? agentId});

  CronJob? find(String id);

  Future<CronJob> create(CronDraft draft, {required Principal by});

  /// Replaces the user's settings of a job; times and counters are kept by the
  /// service. Refused with `revision_conflict` when it is out of date. [by] ends
  /// up in [CronJob.lastChange].
  Future<CronJob> save(CronJob job, {Principal by = Principal.owner});

  Future<void> delete(String id);

  /// Runs the job now, besides its schedule. The same [requestId] never runs it
  /// twice. Refused with `session_busy` while another run is going on. [asker] is
  /// told when it goes wrong, and otherwise with the next message there.
  Future<CronRun> trigger(
    String id, {
    required String requestId,
    String? extraPrompt,
    required Principal by,
    RunAsker? asker,
  });

  /// Stops the run that is going on. Completes when it has ended, as
  /// `interrupted`, and returns false when there was none.
  Future<bool> cancel(String id);

  /// Every result of the job counts as read. Takes its notification away.
  Future<void> markRead(String id);

  /// Why [job], which is due, has not started: the phone is too empty, too hot
  /// or without a network. It starts by itself when that is over. Null when
  /// nothing holds it back. `Catalog.cron` is announced when this changes.
  CronHold? waitingFor(CronJob job);

  /// Newest first.
  List<CronRun> runs(String jobId, {int limit = 20});

  /// What is wrong with sending the answer of [run]. Null when it arrived, when
  /// it is on its way for the first time, and when it was for no messenger.
  /// `Catalog.cron` is announced when this changes.
  UnsentAnswer? unsentOf(CronRun run);

  /// The same for the last run of [job].
  UnsentAnswer? lastUnsentOf(CronJob job);

  /// Sends the answer of the last run again, to the chat it was for, without
  /// running the job again. Does nothing when it is on its way already, and is
  /// refused with `not_found` when there is none to send.
  Future<void> sendAgain(String jobId);

  /// What starts routines apart from the time.
  CronTriggers get triggers;

  /// The reminders that come as messages, the next one first.
  List<ChatReminder> reminders({String? agentId});

  /// Refused when there are too many.
  void remind(ChatReminder reminder);

  /// Nothing of the reminder [id] comes to a chat any more. Returns whether there
  /// was one. The notification of the phone is not part of this.
  bool forgetReminder(String id);

  /// The next [count] times the schedule matches, for a preview. Throws a
  /// `RuntimeRefusal` when it is not valid or never matches. Empty when nobody
  /// can know them.
  List<DateTime> preview(CronSchedule schedule, {int count = 3});
}

abstract interface class SkillService {
  List<SkillInfo> installed(String agentId);

  /// Text of `SKILL.md`, or of one of the supporting files.
  Future<String> read(String agentId, String name, {String? file});

  /// Creates the skill [name] or replaces its `SKILL.md`.
  ///
  /// Refused with `revision_conflict` when there is a [base] and the file says
  /// something else by now. Then nothing is written. The base of a skill that does
  /// not exist is empty. With [keepsOld], what it said goes to the trash of the
  /// agent.
  Future<SkillInfo> write(
    String agentId,
    String name,
    String text, {
    String? base,
    bool keepsOld = false,
  });

  /// Asks the model of the agent how the skill [name] could work on this phone.
  /// Nothing is written: that is for [write], once the user has seen it. Throws an
  /// `LlmException` when no usable answer comes.
  Future<SkillProposal> adapt(String agentId, String name);

  Future<void> setEnabled(String agentId, String name, {required bool enabled});

  /// Its folder goes to the trash of the agent.
  Future<void> remove(String agentId, String name);

  /// For a skill whose folder somebody has taken out of the trash and put into
  /// its place: it is again what it was before [remove], with where it came from,
  /// what its check found and whether it was on. When that is not known, it is
  /// off.
  Future<SkillInfo> readmit(String agentId, String name);

  Future<List<SkillListing>> search(String query, {int limit = 20});

  /// Downloads, checks and installs a skill from a hub or a GitHub repository.
  Future<SkillInfo> install(String agentId, String reference);

  /// Whether there is a token for ClawHub. Nothing needs one.
  Future<bool> isSignedInToHub();

  /// Keeps [token] if ClawHub knows it, and tells whether it does.
  Future<bool> signInToHub(String token);
  Future<void> signOutOfHub();
}

abstract interface class MemoryService {
  /// Entries of `MEMORY.md` or `USER.md`, in order.
  List<String> entries(String agentId, AgentDocument document);

  /// Characters that fit in [document], counted by [memorySize].
  int limitOf(AgentDocument document);

  /// Refused with `revision_conflict` when there is a [base] and the entries are
  /// others by now. Then nothing is written.
  Future<void> replaceAll(
    String agentId,
    AgentDocument document,
    List<String> entries, {
    List<String>? base,
  });
}

abstract interface class ToolService {
  List<Toolset> get toolsets;

  /// Every tool of an agent, enabled or not.
  List<ToolView> toolsOf(String agentId, {Principal by = Principal.owner});

  /// Adds tools from another part of the app, such as `fc_channels`.
  void register(Tool tool);

  /// Runs a tool outside a conversation, for example for a connected Hermes
  /// server that uses this phone. Policy and approvals apply as in a turn.
  Future<ToolResult> invoke(
    String name,
    JsonMap arguments, {
    required String agentId,
    required Principal by,
    CancelToken? cancel,
  });

  /// Standing permissions, also those of single routines.
  List<ApprovalRule> rules({String? agentId});

  /// Lets the routine [routineId] use a tool while nobody is there to ask.
  /// [removeRule] takes it back, and it ends with the routine. Allowing it twice
  /// returns the same rule.
  ///
  /// A tool that uses things the user allows by name needs [only], which is one
  /// of these: a scope of its [ToolActionSummary.grants] with its words. Others
  /// are allowed as a whole.
  ///
  /// It loosens nothing else: a tool that no routine may use is refused with
  /// `permission_denied`, as is a caller that may not administer.
  Future<ApprovalRule> allowInRoutine(
    String routineId,
    String toolName, {
    ({String scope, String label})? only,
    Principal by = Principal.owner,
  });

  /// Lets the routine [routineId] open whatever address of [site], also after it
  /// has read text of others and with things in it that only the agent knows. The
  /// permission has [ApprovalRule.site], and ends as the others do.
  ///
  /// [site] is a host, with its port unless it is the usual one.
  Future<ApprovalRule> allowSiteInRoutine(
    String routineId,
    String site, {
    Principal by = Principal.owner,
  });

  Future<void> removeRule(String id);
}

abstract interface class McpService {
  List<McpServer> get servers;

  /// The tools of the server [name] as it listed them last, whoever may use
  /// them. Empty until it was reached once; [reconnect] asks it again.
  List<ToolDescriptor> toolsFrom(String name);

  /// Adds a server with an address or replaces the one with the same name, and
  /// connects to it. Of a program only its title, `isEnabled` and `agentIds` are
  /// taken, and
  /// a program that is not there already is refused: see [saveProgram].
  ///
  /// [credential] is a bearer token; it goes to the keychain. Without one, the
  /// stored token stays, unless the server moves to another host: a token
  /// belongs to the server it was given for. An empty one removes it.
  ///
  /// [headers] are values for headers such as `X-API-Key`, which are kept and
  /// removed in the same way as the token.
  ///
  /// On another host the agents ask again before they use a tool, whatever was
  /// allowed for the server that was there before.
  Future<McpServer> save(
    McpServer server, {
    String? credential,
    Map<String, String> headers = const {},
  });

  /// Adds a server that is a program, or changes it, and allows it to run on this
  /// phone. Called where the owner has just seen what will run, and nowhere
  /// else: never for a client, an agent or a page.
  ///
  /// [values] are those of its variables. They go to the keychain. A variable
  /// without one keeps the value it has, and an empty value removes it.
  ///
  /// Another program under the same name gets nothing of the one before: neither
  /// its values nor its files, nor what was allowed for its tools. A program is
  /// the same as long as `McpProgramKind.source` is.
  ///
  /// Returns at once. What its command needs is installed in the background, and
  /// then its tools are listed; see [McpServer.state].
  Future<McpServer> saveProgram(
    McpServer server, {
    Map<String, String> values = const {},
  });

  /// The end of what the program of the server [name] wrote to its error output,
  /// without its secrets. Text of strangers. Empty when there is none.
  Future<String> programOutput(String name);

  /// The names of the tools the server at [url] offers to anybody. Keeps nothing
  /// and sends no token, and asks no server in the home network, which nobody has
  /// agreed to reach yet. Refused with the field `credential` when the server
  /// wants a login, and with `url` when it cannot be asked.
  Future<List<String>> peek(Uri url, {CancelToken? cancel});

  /// Deletes the stored token or signs out, and connects without it.
  Future<McpServer> removeCredential(String name);

  /// Starts a sign-in at the service behind [server], which the user finishes in
  /// a browser on this phone. [server] is added once that worked. One that is
  /// there already keeps what it has, and its key until then.
  ///
  /// Refused with a [SignInProblem].
  Future<ServiceSignIn> startSignIn(McpServer server);

  /// Waits for the browser to come back, or takes [redirect], the address where
  /// it ended, when the browser could not reach this phone. Then the server is
  /// there, and its tools are listed. Refused with a [SignInProblem], or with
  /// the field `redirect` for an address of something else. Whoever waits for the
  /// same sign-in gets the same answer.
  Future<McpServer> finishSignIn(String id, {Uri? redirect});

  /// Ends a sign-in that the user gave up. Nothing is changed.
  void cancelSignIn(String id);

  /// Asks the app to show the page of [signIn], because an agent started it with
  /// the consent of the user. Returns whether an app is there to do that.
  bool showSignIn(ServiceSignIn signIn);

  /// The sign-ins to show a page for; see [showSignIn].
  Stream<ServiceSignIn> get signInsToShow;

  Future<void> remove(String name);

  Future<McpServer> reconnect(String name);
}

/// The email accounts agents may use.
abstract interface class MailService {
  /// The one that was added first comes first, and is used when none is named.
  List<MailAccount> get accounts;

  /// Finds the servers, signs in to both and stores the account, whose password
  /// goes to the keychain. An account with the same address is replaced.
  ///
  /// Nothing is stored when it does not work. The refusal then holds a
  /// [MailFault].
  Future<MailAccount> connect(MailSignUp entered);

  /// Changes how the owner is called in what is sent.
  Future<MailAccount> rename(String id, String name);

  /// Signs in to both servers again. Refused with a [MailFault] when it does
  /// not work.
  Future<MailAccount> check(String id);

  /// Forgets the account and its password. The mail stays where it is.
  Future<void> remove(String id);
}

/// The configuration file. Its keys are those of Hermes where both have the
/// setting; see `docs/architecture/runtime.md`.
abstract interface class ConfigService {
  /// Secrets are never part of the configuration.
  ConfigSnapshot get snapshot;

  /// The value at a dotted path such as `approvals.mode`, or its default.
  Object? value(String path);

  /// Merges [patch] into the configuration; null removes a key. Refused with
  /// `revision_conflict` when [baseHash] is not the current hash, and with
  /// `invalid_params` when a value does not fit.
  ///
  /// The programs under `mcp_servers` are refused as well, unless [byOwner]: they
  /// run on the phone, so only the page on which the owner agrees to one may
  /// write them.
  Future<ConfigSnapshot> patch(
    JsonMap patch, {
    String? baseHash,
    bool byOwner = false,
  });

  /// JSON Schema of the configuration, with titles and descriptions.
  JsonMap get schema;

  JsonMap get defaults;
}

/// Files that belong to messages: photos, voice notes, documents.
abstract interface class MediaService {
  /// Copies [bytes] into the store. Equal content is stored once.
  Future<Attachment> import(
    Stream<List<int>> bytes, {
    required String name,
    required String mimeType,
  });

  Attachment? attachment(String id);

  Stream<List<int>> open(BlobRef blob);
}

/// The workspace of an agent. Paths are relative, use forward slashes and
/// cannot leave it, not even through a symbolic link.
abstract interface class FileService {
  Future<List<FileEntry>> list(String agentId, String path);

  Future<List<int>> read(String agentId, String path, {int? maxBytes});

  /// Creates the file or replaces what it says. With a [base] it is refused
  /// with `revision_conflict` when the file does not say that any more, and
  /// nothing is written. A file that is not there says nothing.
  ///
  /// With a [base] the user has edited it, and in the instructions of the agent
  /// their words count as with [AgentService.writeDocument].
  Future<void> write(
    String agentId,
    String path,
    List<int> bytes, {
    List<int>? base,
  });

  Future<void> createDirectory(String agentId, String path);

  /// Refused when there is something at [to]. With [replace] a file takes the
  /// place of another one, which goes to the trash as an earlier version.
  Future<void> move(
    String agentId,
    String from,
    String to, {
    bool replace = false,
  });

  /// Moves the entry to the workspace trash, which keeps it for 30 days.
  Future<void> delete(String agentId, String path);
}

/// Sends messages through the channels, exactly once whenever that is possible.
///
/// Replies to channels are stored here in the same transaction as the reply
/// itself, so a crash between the two cannot lose them.
abstract interface class DeliveryService {
  /// Completes as soon as the message is stored.
  Future<Delivery> enqueue(
    OutgoingMessage message, {
    String? sessionId,
    String? admissionId,
  });

  /// The private chat of the owner on [channel]: where a message goes when only
  /// the messenger is named. Null until the owner has written there. An owner can
  /// have several accounts; [among] are the ids of the one that is meant.
  DeliveryTarget? ownersChat(String channel, {Set<String>? among});

  /// Whether the message that [channel] knows as [externalId] in the chat that
  /// [chatIds] stand for was sent from here. It is known for some weeks.
  bool hasSent(
    String externalId, {
    required String channel,
    required Set<String> chatIds,
  });

  /// Messages that were not sent yet or need a decision, oldest first.
  List<Delivery> get open;

  /// Sends a `failed` or `unknown` message again.
  Future<void> retry(String id);

  Future<void> discard(String id);
}

abstract interface class UsageService {
  /// One row per day, agent, model and source, newest day first.
  List<UsageRow> daily({required DateTime since, String? agentId});
}

/// The key under which a [KeyValueStore] keeps something about an agent. It is
/// deleted with the agent.
String agentKey(String agentId, String name) => 'agent.$agentId/$name';

abstract interface class KeyValueStore {
  String? read(String key);

  /// Null deletes the value. On disk when this returns.
  void write(String key, String? value);

  Map<String, String> readAll(String prefix);
}
