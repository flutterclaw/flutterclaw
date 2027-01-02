import 'dart:async';

import 'package:fc_core/fc_core.dart' show Mutex;
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/agents.dart';
import '../this_phone.dart' show Live, Trouble, TroubleKind;
import 'echoes.dart';
import 'node_link.dart';
import 'storage/deleted_agent.dart';
import 'storage/trash.dart';
import 'wanted_agents.dart';

/// The agents of this phone, behind the wall between the isolates.
final class NodeAgents implements PhoneAgents {
  NodeAgents(this._link);

  final NodeLink _link;
  final Echoes _echoes = Echoes();
  final WantedAgents _wanted = WantedAgents();

  /// Two deletions at the same time could otherwise leave no agent.
  final Mutex _deleting = Mutex();

  late final Mirror<List<AgentProfile>> _all = Mirror(const [], _agentsOf);
  late final Mirror<List<ApprovalRule>> _rules = Mirror(const [], _rulesOf);

  List<Mirror<Object?>> get mirrors => [_all, _rules];

  static Stream<List<AgentProfile>> _agentsOf(LocalNode node) =>
      mirrored(() => node.runtime.agents.all, [
        catalogChanges(node, const {Catalog.agents, Catalog.config}),
      ]);

  static Stream<List<ApprovalRule>> _rulesOf(
    LocalNode node,
  ) => mirrored(node.runtime.tools.rules, [
    // The rules for all agents are in the configuration, and what is turned off
    // for one belongs to that agent.
    catalogChanges(node, const {Catalog.tools, Catalog.config, Catalog.agents}),
  ]);

  Future<void> follow(NodeIsolate node) =>
      (_echoes.follow(node), _wanted.follow(node)).wait;

  Future<void> stop() => (_echoes.stop(), _wanted.stop()).wait;

  void close() {
    _echoes.close();
    _wanted.close();
  }

  @override
  Live<List<AgentProfile>> get all => _all.live;

  @override
  Stream<String> get changed => _echoes.changed;

  @override
  Stream<AgentWanted> get wanted => _wanted.changes;

  @override
  Future<AgentProfile> create(AgentDraft draft) =>
      _link.change((node) => node.runtime.agents.create(draft));

  @override
  Future<AgentProfile> save(AgentProfile agent) => _echoes.hush(
    _link.change(Echoes.noted((runtime) => runtime.agents.save(agent))),
  );

  @override
  Future<String?> delete(String agentId) =>
      _deleting.run(() => _link.change(_deletion(agentId)));

  static Future<String?> Function(LocalNode node) _deletion(String agentId) =>
      (node) => deleteAgent(node.runtime, agentId);

  @override
  Future<String?> beginFirstConversation(String agentId) =>
      _link.change(_beginning(agentId));

  static Future<String?> Function(LocalNode node) _beginning(String agentId) =>
      (node) async =>
          (await node.runtime.prompts.beginFirstConversation(agentId))
              ?.sessionId;

  @override
  Future<String> readDocument(String agentId, AgentDocument document) =>
      _link.read((node) => node.runtime.agents.readDocument(agentId, document));

  @override
  Future<void> writeDocument(
    String agentId,
    AgentDocument document,
    String text, {
    String? base,
  }) => _echoes.hush(
    _link.change(
      Echoes.noted(
        (runtime) =>
            runtime.agents.writeDocument(agentId, document, text, base: base),
      ),
    ),
  );

  @override
  Future<Memories> memories(String agentId, AgentDocument document) =>
      _link.read(
        (node) => Memories(
          entries: node.runtime.memory.entries(agentId, document),
          limit: node.runtime.memory.limitOf(document),
        ),
      );

  @override
  Future<void> setMemories(
    String agentId,
    AgentDocument document,
    List<String> entries, {
    List<String>? base,
  }) => _echoes.hush(
    _link.change(
      Echoes.noted(
        (runtime) =>
            runtime.memory.replaceAll(agentId, document, entries, base: base),
      ),
    ),
  );

  // Skills

  @override
  Future<List<SkillInfo>> skills(String agentId) =>
      _link.read((node) => node.runtime.skills.installed(agentId));

  @override
  Future<String> readSkill(String agentId, String name, {String? file}) =>
      _link.read((node) => node.runtime.skills.read(agentId, name, file: file));

  @override
  Future<SkillInfo> writeSkill(
    String agentId,
    String name,
    String text, {
    String? base,
    bool keepsOld = false,
  }) => _echoes.hush(
    _link.change(
      Echoes.noted(
        (runtime) => runtime.skills.write(
          agentId,
          name,
          text,
          base: base,
          keepsOld: keepsOld,
        ),
      ),
    ),
  );

  @override
  Future<SkillProposal> adaptSkill(String agentId, String name) =>
      _link.read((node) => node.runtime.skills.adapt(agentId, name));

  @override
  Future<void> setSkillEnabled(
    String agentId,
    String name, {
    required bool enabled,
  }) => _echoes.hush(
    _link.change(
      Echoes.noted(
        (runtime) => runtime.skills.setEnabled(agentId, name, enabled: enabled),
      ),
    ),
  );

  @override
  Future<String?> removeSkill(String agentId, String name) => _echoes.hush(
    _link.change(
      Echoes.noted((runtime) => removeSkillToTrash(runtime, agentId, name)),
    ),
  );

  @override
  Future<List<SkillListing>> findSkills(String words) =>
      _link.read((node) => node.runtime.skills.search(words));

  @override
  Future<SkillInfo> installSkill(String agentId, SkillListing skill) =>
      _install(agentId, skill.reference);

  Future<SkillInfo> _install(String agentId, String reference) =>
      _link.change((node) => node.runtime.skills.install(agentId, reference));

  @override
  Future<bool> isSignedInToHub() =>
      _link.read((node) => node.runtime.skills.isSignedInToHub());

  @override
  Future<bool> signInToHub(String token) =>
      _link.change((node) => node.runtime.skills.signInToHub(token));

  @override
  Future<void> signOutOfHub() =>
      _link.change((node) => node.runtime.skills.signOutOfHub());

  // Files

  @override
  Future<List<FileEntry>> files(String agentId, String path) =>
      _link.read((node) => node.runtime.files.list(agentId, path));

  @override
  Future<List<int>> readFile(String agentId, String path, {int? maxBytes}) =>
      _link.read(
        (node) => node.runtime.files.read(agentId, path, maxBytes: maxBytes),
      );

  @override
  Future<void> writeFile(
    String agentId,
    String path,
    List<int> bytes, {
    List<int>? base,
  }) => _link.change(
    (node) => node.runtime.files.write(agentId, path, bytes, base: base),
  );

  @override
  Future<void> createFolder(String agentId, String path) =>
      _link.change((node) => node.runtime.files.createDirectory(agentId, path));

  @override
  Future<void> moveFile(String agentId, String from, String to) =>
      _link.change((node) => node.runtime.files.move(agentId, from, to));

  @override
  Future<String?> deleteFile(String agentId, String path) =>
      _link.change((node) => deleteFileToTrash(node.runtime, agentId, path));

  // Tools

  @override
  Future<AgentTools> tools(String agentId) => _link.read((node) {
    final tools = node.runtime.tools;
    if (node.runtime.agents.find(agentId) == null) {
      throw const Trouble(TroubleKind.notFound, detail: 'No such agent.');
    }
    return AgentTools(sets: tools.toolsets, tools: tools.toolsOf(agentId));
  });

  @override
  Live<List<ApprovalRule>> get rules => _rules.live;

  @override
  Future<ApprovalRule> allowInRoutine(
    String routineId,
    String toolName, {
    ({String scope, String label})? only,
  }) => _link.change(
    (node) =>
        node.runtime.tools.allowInRoutine(routineId, toolName, only: only),
  );

  @override
  Future<ApprovalRule> allowSiteInRoutine(String routineId, String site) =>
      _link.change(
        (node) => node.runtime.tools.allowSiteInRoutine(routineId, site),
      );

  @override
  Future<void> removeRule(String ruleId) =>
      _link.change((node) => node.runtime.tools.removeRule(ruleId));

  @override
  Future<void> sendResultAgain(String routineId) =>
      _link.change((node) => node.runtime.cron.sendAgain(routineId));
}
