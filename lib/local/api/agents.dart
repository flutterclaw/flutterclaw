import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_runtime/fc_runtime.dart'
    show
        AgentDocument,
        AgentDraft,
        AgentProfile,
        ApprovalRule,
        FileEntry,
        SkillInfo,
        SkillListing,
        SkillProposal,
        ToolView,
        Toolset,
        memorySize;

export 'package:fc_llm/fc_llm.dart' show ModelRef;
export 'package:fc_runtime/fc_runtime.dart'
    show
        AgentDocument,
        AgentDraft,
        AgentProfile,
        ApprovalMode,
        ApprovalRule,
        FileEntry,
        PermissionGap,
        RuleEffect,
        SkillInfo,
        SkillListing,
        SkillNeed,
        SkillNeedKind,
        SkillProposal,
        ToolDescriptor,
        ToolRisk,
        ToolRules,
        ToolView,
        Toolset,
        memorySize;

/// The user asked in the chat [chatId] to go on with the agent [agentId].
typedef AgentWanted = ({String chatId, String agentId});

/// The agents of this phone, with everything that belongs to them.
abstract interface class PhoneAgents {
  /// The default one first.
  Live<List<AgentProfile>> get all;

  Future<AgentProfile> create(AgentDraft draft);

  /// Saves an agent made with `copyWith`. Throws `TroubleKind.changed` if
  /// somebody else has changed it in the meantime.
  Future<AgentProfile> save(AgentProfile agent);

  /// With its chats, memory and files. They can be taken back for 30 days, see
  /// `Storage.trash`. The last agent cannot be deleted.
  ///
  /// This, [removeSkill] and [deleteFile] return what `Storage.restore` takes to
  /// undo exactly this, or null when it cannot be undone.
  Future<String?> delete(String agentId);

  /// Lets an agent that is `AgentProfile.isNew` speak first, in a new chat, whose
  /// id is returned. Null when it has met the user or no account answers: then
  /// the user has the first word.
  Future<String?> beginFirstConversation(String agentId);

  Future<String> readDocument(String agentId, AgentDocument document);

  /// Throws `TroubleKind.changed`, and writes nothing, when the document does not
  /// say [base] any more: the agent may write in it at the same time.
  Future<void> writeDocument(
    String agentId,
    AgentDocument document,
    String text, {
    String? base,
  });

  /// What the agent remembers, one entry each.
  Future<Memories> memories(String agentId, AgentDocument document);

  /// Throws `TroubleKind.changed`, and writes nothing, when the entries are not
  /// those of [base] any more.
  Future<void> setMemories(
    String agentId,
    AgentDocument document,
    List<String> entries, {
    List<String>? base,
  });

  /// Emits when an agent has changed its own documents or skills.
  Stream<String> get changed;

  /// Emits when an answer is over in which the user asked for another agent.
  Stream<AgentWanted> get wanted;

  // Skills.

  Future<List<SkillInfo>> skills(String agentId);

  /// Its instructions, or one of its files. Throws `TroubleKind.unsupported` for
  /// a file that is not text.
  Future<String> readSkill(String agentId, String name, {String? file});

  /// Creates a skill or replaces its instructions. Throws `TroubleKind.changed`,
  /// and writes nothing, when they are not [base] any more: the agent may change
  /// its skills at the same time. The base of a new skill is empty. With
  /// [keepsOld], what it said goes to the trash.
  Future<SkillInfo> writeSkill(
    String agentId,
    String name,
    String text, {
    String? base,
    bool keepsOld = false,
  });

  /// Lets the agent work out how a skill could do without what this phone does
  /// not have. Takes as long as a long answer, and changes nothing.
  Future<SkillProposal> adaptSkill(String agentId, String name);
  Future<void> setSkillEnabled(
    String agentId,
    String name, {
    required bool enabled,
  });
  Future<String?> removeSkill(String agentId, String name);

  /// Looks for skills on the internet.
  Future<List<SkillListing>> findSkills(String words);
  Future<SkillInfo> installSkill(String agentId, SkillListing skill);

  /// Whether there is a token for ClawHub, where [findSkills] looks. It works
  /// without.
  Future<bool> isSignedInToHub();

  /// Keeps [token] if ClawHub knows it, and tells whether it does.
  Future<bool> signInToHub(String token);
  Future<void> signOutOfHub();

  // Files. Paths are relative to the folder of the agent, `.` is the first one.

  Future<List<FileEntry>> files(String agentId, String path);
  Future<List<int>> readFile(String agentId, String path, {int? maxBytes});

  /// Creates a file or replaces what it says. With a [base] it throws
  /// `TroubleKind.changed`, and writes nothing, when the file does not say that
  /// any more: the agent writes in its files too.
  Future<void> writeFile(
    String agentId,
    String path,
    List<int> bytes, {
    List<int>? base,
  });
  Future<void> createFolder(String agentId, String path);
  Future<void> moveFile(String agentId, String from, String to);
  Future<String?> deleteFile(String agentId, String path);

  // Tools.

  /// Everything an agent could use, with the reason when it cannot. Switched on
  /// and off by set, with `AgentProfile.disabledToolsets`.
  Future<AgentTools> tools(String agentId);

  /// What the agent may do without asking, because the user said "always".
  Live<List<ApprovalRule>> get rules;

  /// Lets the routine [routineId] use a tool while nobody is there to ask.
  /// [removeRule] takes it back, and it ends with the routine.
  ///
  /// A tool that is allowed for each thing by itself, such as other apps, needs
  /// [only], which says what.
  ///
  /// Throws `TroubleKind.refusedByMachine` for a tool that no routine may use.
  Future<ApprovalRule> allowInRoutine(
    String routineId,
    String toolName, {
    ({String scope, String label})? only,
  });

  /// Lets the routine [routineId] open whatever address of [site], also with
  /// something in it that only the agent knows.
  Future<ApprovalRule> allowSiteInRoutine(String routineId, String site);
  Future<void> removeRule(String ruleId);

  /// Sends the last result of the routine [routineId] again to the chat that did
  /// not take it, without running it. Throws `TroubleKind.notFound` when there is
  /// none.
  Future<void> sendResultAgain(String routineId);
}

/// What an agent remembers in one document.
final class Memories {
  const Memories({required this.entries, required this.limit});

  final List<String> entries;

  /// In characters. What is beyond it, the agent does not see.
  final int limit;

  int get size => memorySize(entries);
}

final class AgentTools {
  const AgentTools({required this.sets, required this.tools});

  final List<Toolset> sets;
  final List<ToolView> tools;
}
