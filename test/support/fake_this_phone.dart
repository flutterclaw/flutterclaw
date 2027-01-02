import 'dart:async';
import 'dart:convert';

import 'package:fc_client/fc_client.dart' show LiveValue;
import 'package:fc_core/fc_core.dart' show Phrases;
import 'package:fc_llm/fc_llm.dart'
    show LlmException, LlmFailure, LlmUsage, knownProviderInfos;
import 'package:fc_runtime/fc_runtime.dart' show configSchemaIn;
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutterclaw/local/this_phone.dart';

import 'fake_calls.dart';

/// What the screens asked the phone for. Shared by all parts of [FakeThisPhone].
final class CallLog {
  final List<String> all = [];
  Trouble? nextTrouble;

  /// What every call waits for.
  Future<void>? delay;

  /// Waits like something that goes to disk or to the network.
  Future<void> check(String call) async {
    all.add(call);
    if (delay case final delay?) await delay;
    final trouble = nextTrouble;
    nextTrouble = null;
    await Future<void>.value();
    if (trouble != null) throw trouble;
  }
}

/// The administration of this phone, in memory. Tests fill it, change it and look
/// at [calls].
///
/// Whoever needs more adds it here; nothing may be taken away.
final class FakeThisPhone implements ThisPhone {
  FakeThisPhone({
    PhoneState state = const PhoneReady(),
    List<AgentProfile>? agents,
    List<ProviderView>? accounts,
    DefaultModels models = const DefaultModels(
      model: ModelRef('anthropic', 'claude-sonnet-5-6'),
    ),
  }) : state = LiveValue(state) {
    this.agents = FakePhoneAgents(_calls, agents ?? [agentNamed('Molty')]);
    this.accounts = FakeAccounts(_calls, accounts ?? sampleAccounts, models);
    channels = FakeChannels(_calls);
    services = FakeServices(_calls);
    mail = FakeMail(_calls);
    webSearch = FakeWebSearch(_calls);
    mediaWork = FakeMediaWork(_calls);
    voiceCalls = FakeVoiceCalls(_calls);
    connections = FakeConnections(_calls);
    shellCommands = FakeShellCommands(_calls);
    settings = FakePhoneSettings(_calls);
    storage = FakeStorage(_calls);
    triggers = FakeTriggers(_calls);
    chatReminders = FakeChatReminders(_calls);
    this.agents.onThrownAway = storage.throwAway;
    settings.onChanged = () =>
        this.agents.followRules(settings['approvals.tools']);
  }

  final _calls = CallLog();

  /// What the screens asked for, in words.
  List<String> get calls => _calls.all;

  /// Thrown by the next call.
  set nextTrouble(Trouble? value) => _calls.nextTrouble = value;

  /// Everything that is asked for takes until then. Null for no time at all.
  set delay(Future<void>? value) => _calls.delay = value;

  @override
  final LiveValue<PhoneState> state;

  @override
  final LiveValue<PhoneEnergy> energy = LiveValue(const PhoneEnergy());

  @override
  late final FakePhoneAgents agents;

  @override
  late final FakeAccounts accounts;

  @override
  late final FakeChannels channels;

  @override
  late final FakeServices services;

  @override
  late final FakeMail mail;

  @override
  late final FakeWebSearch webSearch;

  @override
  late final FakeMediaWork mediaWork;

  @override
  late final FakeVoiceCalls voiceCalls;

  @override
  late final FakeConnections connections;

  @override
  late final FakeShellCommands shellCommands;

  @override
  late final FakePhoneSettings settings;

  @override
  late final FakeStorage storage;

  @override
  late final FakeTriggers triggers;

  @override
  late final FakeChatReminders chatReminders;

  @override
  Future<void> restart() async {
    await _calls.check('restart');
    state.value = const PhoneReady();
  }

  @override
  Future<void> startWithoutOldVersion() async {
    await _calls.check('start without the old version');
    state.value = const PhoneReady();
  }
}

AgentProfile agentNamed(
  String name, {
  String id = 'default',
  String emoji = '🦞',
  int hue = 0,
  String description = '',
  bool isDefault = true,
  ModelRef? model,
  bool isNew = false,
}) => AgentProfile(
  id: id,
  name: name,
  home: '/agents/$id',
  workspace: '/agents/$id/workspace',
  createdAt: DateTime(2026),
  emoji: emoji,
  hue: hue,
  description: description,
  isDefault: isDefault,
  model: model,
  isNew: isNew,
);

/// An account with a key that ends in [keyEnd], or one that somebody [signedInAs]
/// has signed in to.
ProviderView accountNamed(
  String id,
  String name, {
  bool isConnected = false,
  String? keyEnd,
  bool? isSignedIn,
  String? signedInAs,
  Set<ProviderAuth> auth = const {ProviderAuth.apiKey},
  int modelCount = 0,
  bool isCustom = false,
  Uri? baseUrl,
  LlmException? problem,
  List<ProviderKey>? keys,
  bool? hasCredit,
}) {
  final known = knownProviderInfos.where((info) => info.id == id).firstOrNull;
  return ProviderView(
    id: id,
    name: name,
    baseUrl: baseUrl ?? Uri.https('api.$id.com'),
    auth: auth,
    isConfigured: isConnected,
    accountLabel:
        signedInAs ??
        (isSignedIn ?? false
            ? 'Signed in'
            : keyEnd == null
            ? null
            : 'sk-…$keyEnd'),
    isSignedIn: isSignedIn ?? signedInAs != null,
    signedInAs: signedInAs,
    keyEnd: keyEnd == null || keyEnd.isEmpty ? null : keyEnd,
    problem: problem,
    keyUrl: Uri.https('$id.com', '/keys'),
    billingUrl: isCustom ? null : Uri.https('$id.com', '/billing'),
    modelCount: modelCount,
    isCustom: isCustom,
    summary: known?.summary,
    keyHint: known?.keyHint,
    isFreeToTry: known?.isFreeToTry ?? false,
    hasCredit: hasCredit,
    isLocal: known?.isLocal ?? isCustom,
    keys:
        keys ??
        [
          if (keyEnd != null || signedInAs != null)
            ProviderKey(
              id: 'key-1',
              label: signedInAs ?? 'sk-…$keyEnd',
              isSignedIn: signedInAs != null,
              keyEnd: keyEnd == null || keyEnd.isEmpty ? null : keyEnd,
            ),
        ],
  );
}

/// One of the keys of an account.
ProviderKey keyNamed(
  String id, {
  String? name,
  String? keyEnd,
  bool hasProblem = false,
  bool isPaused = false,
  CredentialRest? rest,
}) => ProviderKey(
  id: id,
  label: name ?? (keyEnd == null ? '••••' : 'sk-…$keyEnd'),
  keyEnd: keyEnd,
  hasProblem: hasProblem,
  isPaused: isPaused,
  rest: rest,
);

final List<ProviderView> sampleAccounts = [
  accountNamed(
    'anthropic',
    'Anthropic',
    isConnected: true,
    keyEnd: '3fA9',
    modelCount: 9,
  ),
  accountNamed(
    'openai',
    'OpenAI',
    auth: {ProviderAuth.browser, ProviderAuth.apiKey},
  ),
  accountNamed(
    'openrouter',
    'OpenRouter',
    auth: {ProviderAuth.browser, ProviderAuth.apiKey},
  ),
  accountNamed('google', 'Google Gemini'),
  accountNamed('groq', 'Groq'),
  accountNamed('deepseek', 'DeepSeek'),
  accountNamed('xai', 'xAI'),
  accountNamed('mistral', 'Mistral'),
  accountNamed('ollama', 'Ollama', auth: {ProviderAuth.none}),
];

final class FakePhoneAgents implements PhoneAgents {
  FakePhoneAgents(this._calls, List<AgentProfile> agents)
    : all = LiveValue(agents) {
    rules.changes.listen((_) => _applyRules());
    all.changes.listen((_) => _applyRules());
  }

  final CallLog _calls;

  @override
  final LiveValue<List<AgentProfile>> all;

  /// What `approvals.tools` says, read by the same code as in the runtime.
  ToolRules _rulesForAll = ToolRules.parse(null);

  void followRules(Object? setting) {
    _rulesForAll = ToolRules.parse(setting);
    _applyRules();
  }

  void _applyRules() {
    final tools = {
      for (final tool in toolsOfAll.tools)
        tool.descriptor.name: tool.descriptor,
    };
    final told = [
      for (final rule in rules.value)
        switch (tools[rule.toolName]) {
          final tool? => rule.told(
            ruleForAll: _rulesForAll.effectOn(tool),
            gap: _isOff(rule.agentId, tool)
                ? PermissionGap.toolsOff
                : rule.gap == PermissionGap.toolsOff
                ? null
                : rule.gap,
            reachesRoutines: rule.reachesRoutines,
          ),
          null => rule,
        },
    ];
    final isTold = [
      for (final (index, rule) in rules.value.indexed)
        rule.ruleForAll == told[index].ruleForAll &&
            rule.gap == told[index].gap,
    ].every((isSame) => isSame);
    if (!isTold) rules.value = told;
  }

  bool _isOff(String agentId, ToolDescriptor tool) => all.value.any(
    (agent) =>
        agent.id == agentId && agent.disabledToolsets.contains(tool.toolset),
  );

  @override
  final LiveValue<List<ApprovalRule>> rules = LiveValue(const []);

  final StreamController<String> changes = StreamController.broadcast();
  final Map<(String, AgentDocument), String> documents = {};
  final Map<(String, AgentDocument), List<String>> remembered = {};
  final Map<String, List<SkillInfo>> skillsOf = {};
  final Map<String, String> skillTexts = {};
  final Map<(String, String), List<int>> contents = {};
  final Set<(String, String)> folders = {};
  List<SkillListing> listings = const [];
  AgentTools toolsOfAll = const AgentTools(sets: [], tools: []);

  /// Thrown by everything that only reads documents, skills and tools, for as
  /// long as it is set.
  Trouble? unreadable;

  /// Keeps what was deleted, and returns its id in the trash. It is there again
  /// after the given function.
  String Function(TrashKind kind, String name, void Function() putBack)?
  onThrownAway;

  /// What the agent does in the moment before the next text is written.
  void Function()? agentIsFaster;

  void _letAgentGoFirst() {
    final act = agentIsFaster;
    agentIsFaster = null;
    act?.call();
  }

  void _checkReadable() {
    if (unreadable case final trouble?) throw trouble;
  }

  @override
  Stream<String> get changed => changes.stream;

  /// Chats in which the user asked for another agent.
  final StreamController<AgentWanted> wishes = StreamController.broadcast();

  @override
  Stream<AgentWanted> get wanted => wishes.stream;

  /// The chat in which a new agent speaks first. Null while none can.
  String? Function(String agentId)? onFirstConversation;

  @override
  Future<String?> beginFirstConversation(String agentId) async {
    await _calls.check('first conversation of $agentId');
    return onFirstConversation?.call(agentId);
  }

  AgentProfile _of(String id) => all.value.firstWhere((a) => a.id == id);

  @override
  Future<AgentProfile> create(AgentDraft draft) async {
    await _calls.check('create ${draft.name}');
    final agent = AgentProfile(
      id: draft.id ?? draft.name.toLowerCase().replaceAll(' ', '-'),
      name: draft.name,
      home: '/agents/new',
      workspace: '/agents/new/workspace',
      createdAt: DateTime.now(),
      emoji: draft.emoji,
      hue: draft.hue ?? all.value.length,
      description: draft.description,
      model: draft.model,
      isDefault: all.value.isEmpty,
    );
    documents[(agent.id, AgentDocument.soul)] = draft.soul ?? '';
    all.value = [...all.value, agent];
    return agent;
  }

  @override
  Future<AgentProfile> save(AgentProfile agent) async {
    await _calls.check('save ${agent.id}');
    all.value = [
      for (final other in all.value)
        if (other.id == agent.id)
          agent
        else
          agent.isDefault ? other.copyWith(isDefault: false) : other,
    ]..sort((a, b) => (b.isDefault ? 1 : 0) - (a.isDefault ? 1 : 0));
    return _of(agent.id);
  }

  @override
  Future<String?> delete(String agentId) async {
    await _calls.check('delete $agentId');
    final gone = _of(agentId);
    final id = onThrownAway?.call(
      TrashKind.agent,
      gone.name,
      () => all.value = [...all.value, gone.copyWith(isDefault: false)],
    );
    final others = all.value.where((agent) => agent.id != agentId).toList();
    if (gone.isDefault && others.isNotEmpty) {
      others[0] = others[0].copyWith(isDefault: true);
    }
    all.value = others;
    return id;
  }

  @override
  Future<String> readDocument(String agentId, AgentDocument document) async {
    _checkReadable();
    return documents[(agentId, document)] ?? '';
  }

  @override
  Future<void> writeDocument(
    String agentId,
    AgentDocument document,
    String text, {
    String? base,
  }) async {
    await _calls.check('write ${document.fileName}');
    _letAgentGoFirst();
    if (base != null && base != (documents[(agentId, document)] ?? '')) {
      throw const Trouble(TroubleKind.changed);
    }
    documents[(agentId, document)] = text;
  }

  @override
  Future<Memories> memories(String agentId, AgentDocument document) async {
    _checkReadable();
    return Memories(
      entries: remembered[(agentId, document)] ?? const [],
      limit: document == AgentDocument.user ? 1375 : 2200,
    );
  }

  @override
  Future<void> setMemories(
    String agentId,
    AgentDocument document,
    List<String> entries, {
    List<String>? base,
  }) async {
    await _calls.check('remember ${entries.length}');
    _letAgentGoFirst();
    final now = remembered[(agentId, document)] ?? const [];
    if (base != null && !listEquals(base, now)) {
      throw const Trouble(TroubleKind.changed);
    }
    remembered[(agentId, document)] = entries;
  }

  @override
  Future<List<SkillInfo>> skills(String agentId) async {
    _checkReadable();
    return skillsOf[agentId] ?? const [];
  }

  @override
  Future<String> readSkill(String agentId, String name, {String? file}) async {
    if (file == null) {
      final isThere = skillsOf[agentId]?.any((skill) => skill.name == name);
      if (isThere == false) throw const Trouble(TroubleKind.notFound);
      return skillTexts[name] ?? '# $name\n\nWhat to do.';
    }
    return skillTexts['$name/$file'] ??
        // As for something that is not text.
        (throw const Trouble(TroubleKind.unsupported));
  }

  @override
  Future<SkillInfo> writeSkill(
    String agentId,
    String name,
    String text, {
    String? base,
    bool keepsOld = false,
  }) async {
    await _calls.check('write skill $name${keepsOld ? ', keep the old' : ''}');
    _letAgentGoFirst();
    final isThere = skillsOf[agentId]?.any((skill) => skill.name == name);
    final now = isThere ?? false ? await readSkill(agentId, name) : '';
    if (base != null && base != now) {
      throw const Trouble(TroubleKind.changed);
    }
    skillTexts[name] = text;
    final skill = SkillInfo(name: name, description: name, origin: 'user');
    skillsOf[agentId] = [
      for (final other in skillsOf[agentId] ?? const <SkillInfo>[])
        if (other.name != name) other,
      skill,
    ];
    return skill;
  }

  /// What [adaptSkill] answers.
  SkillProposal? proposal;

  @override
  Future<SkillProposal> adaptSkill(String agentId, String name) async {
    await _calls.check('adapt skill $name');
    return proposal!;
  }

  @override
  Future<void> setSkillEnabled(
    String agentId,
    String name, {
    required bool enabled,
  }) async {
    await _calls.check('skill $name $enabled');
    skillsOf[agentId] = [
      for (final skill in skillsOf[agentId] ?? const <SkillInfo>[])
        if (skill.name == name)
          SkillInfo(
            name: skill.name,
            description: skill.description,
            origin: skill.origin,
            category: skill.category,
            version: skill.version,
            isEnabled: enabled,
            unavailableReason: skill.unavailableReason,
            need: skill.need,
            sourceUrl: skill.sourceUrl,
            files: skill.files,
            useCount: skill.useCount,
            lastUsedAt: skill.lastUsedAt,
            warnings: skill.warnings,
          )
        else
          skill,
    ];
  }

  @override
  Future<String?> removeSkill(String agentId, String name) async {
    await _calls.check('remove skill $name');
    final skills = skillsOf[agentId] ?? const [];
    final gone = skills.where((skill) => skill.name == name).firstOrNull;
    if (gone == null) return null;
    final id = onThrownAway?.call(
      TrashKind.skill,
      name,
      () => skillsOf[agentId] = [...?skillsOf[agentId], gone],
    );
    skillsOf[agentId] = [...skills]..remove(gone);
    return id;
  }

  @override
  Future<List<SkillListing>> findSkills(String words) async {
    await _calls.check('find $words');
    return [
      for (final skill in listings)
        if ('${skill.name} ${skill.description}'.toLowerCase().contains(
          words.toLowerCase(),
        ))
          skill,
    ];
  }

  /// The token of ClawHub that was entered. The hub knows only [goodHubToken].
  String? hubToken;
  static const String goodHubToken = 'clh-good-token';

  @override
  Future<bool> isSignedInToHub() async => hubToken != null;

  @override
  Future<bool> signInToHub(String token) async {
    await _calls.check('sign in to the hub');
    if (token != goodHubToken) return false;
    hubToken = token;
    return true;
  }

  @override
  Future<void> signOutOfHub() async {
    await _calls.check('sign out of the hub');
    hubToken = null;
  }

  /// What downloaded skills call themselves, by reference, where that is another
  /// name than the one they were found by.
  final Map<String, String> namesOfSkills = {};

  @override
  Future<SkillInfo> installSkill(String agentId, SkillListing skill) async {
    await _calls.check('install ${skill.name}');
    final info = SkillInfo(
      name: namesOfSkills[skill.reference] ?? skill.name,
      description: skill.description,
      origin: 'hub',
      reference: skill.reference,
      version: skill.version,
    );
    skillsOf[agentId] = [...?skillsOf[agentId], info];
    return info;
  }

  @override
  Future<List<FileEntry>> files(String agentId, String path) async {
    await _calls.check('files $path');
    _checkReadable();
    bool isIn(String other) =>
        path == '.' ? !other.contains('/') : _parentOf(other) == path;
    return [
      for (final (agent, folder) in folders)
        if (agent == agentId && isIn(folder))
          FileEntry(
            name: folder.split('/').last,
            path: folder,
            isDirectory: true,
            bytes: 0,
            modifiedAt: DateTime(2026, 3, 18),
          ),
      for (final MapEntry(key: (agent, file), value: bytes) in contents.entries)
        if (agent == agentId && isIn(file))
          FileEntry(
            name: file.split('/').last,
            path: file,
            isDirectory: false,
            bytes: bytes.length,
            modifiedAt: DateTime(2026, 3, 18, 9),
          ),
    ];
  }

  static String _parentOf(String path) =>
      path.contains('/') ? path.substring(0, path.lastIndexOf('/')) : '.';

  /// Puts a file there, and its folder.
  void addFile(String agentId, String path, [String text = '']) {
    contents[(agentId, path)] = utf8.encode(text);
    if (_parentOf(path) case final folder when folder != '.') {
      folders.add((agentId, folder));
    }
  }

  @override
  Future<List<int>> readFile(
    String agentId,
    String path, {
    int? maxBytes,
  }) async {
    final bytes = contents[(agentId, path)] ?? const [];
    return maxBytes == null ? bytes : bytes.take(maxBytes).toList();
  }

  @override
  Future<void> writeFile(
    String agentId,
    String path,
    List<int> bytes, {
    List<int>? base,
  }) async {
    await _calls.check('write $path');
    if (base != null &&
        !listEquals(base, contents[(agentId, path)] ?? const <int>[])) {
      throw const Trouble(TroubleKind.changed);
    }
    contents[(agentId, path)] = bytes;
  }

  @override
  Future<void> createFolder(String agentId, String path) async {
    await _calls.check('create folder $path');
    folders.add((agentId, path));
  }

  @override
  Future<void> moveFile(String agentId, String from, String to) async {
    await _calls.check('move $from $to');
    if (contents.remove((agentId, from)) case final bytes?) {
      contents[(agentId, to)] = bytes;
    } else if (folders.remove((agentId, from))) {
      folders.add((agentId, to));
    }
  }

  @override
  Future<String?> deleteFile(String agentId, String path) async {
    await _calls.check('delete $path');
    final bytes = contents.remove((agentId, path));
    folders.remove((agentId, path));
    return onThrownAway?.call(
      TrashKind.file,
      path.split('/').last,
      () => bytes == null
          ? folders.add((agentId, path))
          : contents[(agentId, path)] = bytes,
    );
  }

  @override
  Future<AgentTools> tools(String agentId) async {
    _checkReadable();
    return AgentTools(
      sets: toolsOfAll.sets,
      tools: [
        for (final tool in toolsOfAll.tools)
          if (_rulesForAll.effectOn(tool.descriptor) case final rule)
            ToolView(
              descriptor: tool.descriptor,
              isEnabled:
                  tool.isEnabled &&
                  rule != RuleEffect.deny &&
                  !_isOff(agentId, tool.descriptor),
              isAvailable: tool.isAvailable,
              unavailableReason: tool.unavailableReason,
              rule: rule,
            ),
      ],
    );
  }

  @override
  Future<ApprovalRule> allowInRoutine(
    String routineId,
    String toolName, {
    ({String scope, String label})? only,
  }) async {
    await _calls.check(
      'allow ${[toolName, ?only?.scope].join(' ')} in $routineId',
    );
    final known = rules.value.where(
      (rule) =>
          rule.routineId == routineId &&
          rule.toolName == toolName &&
          rule.scope == (only?.scope ?? '') &&
          rule.gap != PermissionGap.toolChanged,
    );
    if (known.isNotEmpty) return known.first;
    final rule = ApprovalRule(
      id: ['rule', routineId, toolName, ?only?.scope].join('-'),
      agentId: all.value.first.id,
      routineId: routineId,
      toolName: toolName,
      scope: only?.scope ?? '',
      label: only?.label ?? toolName,
      createdAt: DateTime.utc(2026),
    );
    rules.value = [...rules.value, rule];
    return rule;
  }

  @override
  Future<void> sendResultAgain(String routineId) =>
      _calls.check('send the result of $routineId again');

  @override
  Future<ApprovalRule> allowSiteInRoutine(String routineId, String site) =>
      allowInRoutine(
        routineId,
        ApprovalRule.ofSites,
        only: (scope: ApprovalRule.scopeOfSite(site), label: site),
      );

  @override
  Future<void> removeRule(String ruleId) async {
    await _calls.check('remove rule $ruleId');
    rules.value = [
      for (final rule in rules.value)
        if (rule.id != ruleId) rule,
    ];
  }
}

final class FakeAccounts implements Accounts {
  FakeAccounts(this._calls, List<ProviderView> accounts, DefaultModels models)
    : all = LiveValue(accounts),
      models = LiveValue(models);

  final CallLog _calls;

  @override
  final LiveValue<List<ProviderView>> all;

  @override
  final LiveValue<DefaultModels> models;

  @override
  final LiveValue<bool> isInMainlandChina = LiveValue(false);

  final Map<String, List<ModelInfo>> modelsBy = {};

  /// What a sign-in shows before it succeeds.
  List<AccountSignIn> signInSteps = [
    AccountInBrowser(page: Uri.https('example.com', '/sign-in')),
  ];

  /// Whether the user finishes in the browser.
  Completer<void> signedIn = Completer()..complete();

  @override
  Future<void> setDefault(ModelRef model, {List<ModelRef>? fallbacks}) async {
    await _calls.check('default ${model.model}');
    models.value = DefaultModels(
      model: model,
      fallbacks: fallbacks ?? models.value.fallbacks,
    );
  }

  @override
  Future<void> setFallbacks(List<ModelRef>? fallbacks) async {
    await _calls.check('fallbacks');
    models.value = DefaultModels(
      model: models.value.model,
      fallbacks: fallbacks,
    );
  }

  @override
  Future<List<ModelInfo>> modelsOf(
    String providerId, {
    bool refresh = false,
  }) async {
    await _calls.check('models of $providerId');
    return modelsBy[providerId] ?? const [];
  }

  ProviderView _of(String id) => all.value.firstWhere((view) => view.id == id);

  ProviderView _put(ProviderView next) {
    all.value = [
      for (final account in all.value) account.id == next.id ? next : account,
      if (all.value.every((account) => account.id != next.id)) next,
    ];
    return next;
  }

  ProviderView _set(
    String id, {
    required bool isConnected,
    String? keyEnd,
    String? signedInAs,
    String? name,
    Uri? baseUrl,
    LlmException? problem,
    List<ProviderKey>? keys,
  }) {
    final old = _of(id);
    return _put(
      ProviderView(
        id: old.id,
        name: name ?? old.name,
        baseUrl: baseUrl ?? old.baseUrl,
        auth: old.auth,
        isConfigured: isConnected,
        isCustom: old.isCustom,
        accountLabel: signedInAs ?? (keyEnd == null ? null : 'sk-…$keyEnd'),
        isSignedIn: signedInAs != null,
        signedInAs: signedInAs,
        keyEnd: keyEnd,
        keyUrl: old.keyUrl,
        billingUrl: old.billingUrl,
        summary: old.summary,
        keyHint: old.keyHint,
        isLocal: old.isLocal,
        isFreeToTry: old.isFreeToTry,
        hasCredit: old.hasCredit,
        modelCount: isConnected ? 5 : 0,
        problem: problem,
        keys: isConnected ? keys ?? old.keys : const [],
      ),
    );
  }

  int _keys = 1;

  /// With a key, as the only one or after the others.
  @override
  Future<ProviderView> connect(
    String providerId, {
    String? key,
    bool reserve = false,
    String? region,
  }) async {
    await _calls.check(
      'connect $providerId${reserve ? ' in reserve' : ''}'
      '${region == null ? '' : ' in $region'}',
    );
    final old = _of(providerId);
    if (key == null) return _withKeys(old, old.keys);
    final added = keyNamed(
      'key-${++_keys}',
      keyEnd: key.length < 12 ? null : key.substring(key.length - 4),
    );
    return _withKeys(old, [if (reserve) ...old.keys, added]);
  }

  @override
  Future<ProviderView> removeKey(String providerId, String keyId) async {
    await _calls.check('remove $keyId of $providerId');
    final old = _of(providerId);
    return _withKeys(old, [
      for (final key in old.keys)
        if (key.id != keyId) key,
    ]);
  }

  @override
  Future<ProviderView> changeKey(
    String providerId,
    String keyId, {
    String? name,
    bool? isPaused,
  }) async {
    await _calls.check(
      'change $keyId of $providerId:'
      '${name == null ? '' : ' name "$name"'}'
      '${isPaused == null ? '' : ' paused $isPaused'}',
    );
    final old = _of(providerId);
    return _withKeys(old, [
      for (final key in old.keys)
        if (key.id != keyId)
          key
        else
          keyNamed(
            key.id,
            name: name == '' ? null : name ?? key.label,
            keyEnd: key.keyEnd,
            isPaused: isPaused ?? key.isPaused,
          ),
    ]);
  }

  ProviderView _withKeys(ProviderView old, List<ProviderKey> keys) => _set(
    old.id,
    isConnected: true,
    keyEnd: keys.firstOrNull?.keyEnd,
    signedInAs: keys.isEmpty || keys.first.isSignedIn ? old.signedInAs : null,
    keys: keys,
  );

  @override
  Future<ProviderView> connectOwn({
    required String name,
    required Uri address,
    String? key,
    String? id,
  }) async {
    await _calls.check('connect $address${id == null ? '' : ' as $id'}');
    if (id != null) {
      return _set(id, isConnected: true, name: name, baseUrl: address);
    }
    return _put(
      ProviderView(
        id: name.toLowerCase(),
        name: name,
        baseUrl: address,
        auth: const {ProviderAuth.none},
        isConfigured: true,
        isCustom: true,
        modelCount: modelsBy[name.toLowerCase()]?.length ?? 0,
      ),
    );
  }

  @override
  Future<ProviderView> check(String providerId) async {
    await _calls.check('check $providerId');
    final old = _of(providerId);
    return _set(
      providerId,
      isConnected: true,
      keyEnd: old.keyEnd,
      signedInAs: old.signedInAs,
      // Whether there is credit shows only with an answer.
      problem: old.problem?.failure == LlmFailure.billing ? old.problem : null,
    );
  }

  @override
  Stream<AccountSignIn> signIn(String providerId) async* {
    await _calls.check('sign in $providerId');
    yield* Stream.fromIterable(signInSteps);
    await signedIn.future;
    yield AccountConnected(
      _set(providerId, isConnected: true, signedInAs: 'ana@example.com'),
    );
  }

  @override
  Future<void> endedAt(String signInId, Uri address) async {
    await _calls.check('ended at $address');
    if (!signedIn.isCompleted) signedIn.complete();
  }

  @override
  Future<void> disconnect(String providerId) async {
    await _calls.check('disconnect $providerId');
    if (_of(providerId).isCustom) {
      all.value = [
        for (final account in all.value)
          if (account.id != providerId) account,
      ];
    } else {
      _set(providerId, isConnected: false);
    }
  }
}

final class FakeChannels implements Channels {
  FakeChannels(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<List<ChannelView>> all = LiveValue([
    for (final (id, name) in const [
      ('whatsapp', 'WhatsApp'),
      ('telegram', 'Telegram'),
      ('discord', 'Discord'),
      ('slack', 'Slack'),
      ('signal', 'Signal'),
    ])
      ChannelView(
        id: id,
        name: name,
        isConfigured: false,
        isEnabled: false,
        state: 'off',
      ),
  ]);

  @override
  final LiveValue<List<SenderRequest>> requests = LiveValue(const []);

  @override
  final LiveValue<String?> oldWhatsApp = LiveValue(null);

  @override
  Future<void> takeOverOldWhatsApp() async {
    await _calls.check('take over the old WhatsApp');
    oldWhatsApp.value = null;
  }

  @override
  Future<void> declineOldWhatsApp() async {
    await _calls.check('decline the old WhatsApp');
    oldWhatsApp.value = null;
  }

  final Map<String, List<ChannelField>> fields = {
    'telegram': const [
      ChannelField(key: 'token', label: 'Bot token', isSecret: true),
    ],
  };
  final Map<String, Map<String, Object?>> settings = {};

  void put(ChannelView channel) => all.value = [
    for (final other in all.value) other.id == channel.id ? channel : other,
  ];

  ChannelView _of(String id) => all.value.firstWhere((c) => c.id == id);

  @override
  List<ChannelField> fieldsOf(String channelId) =>
      fields[channelId] ?? const [];

  @override
  Future<Map<String, Object?>> settingsOf(String channelId) async =>
      settings[channelId] ?? const {};

  @override
  Future<ChannelView> save(
    String channelId, {
    Map<String, Object?> settings = const {},
    Map<String, String?> secrets = const {},
    bool canWait = false,
  }) async {
    if (!canWait) {
      await _calls.check('save $channelId ${settings.keys.join(' ')}');
    }
    this.settings[channelId] = {...?this.settings[channelId], ...settings};
    put(
      ChannelView(
        id: channelId,
        name: _of(channelId).name,
        isConfigured: true,
        isEnabled: true,
        state: canWait ? 'connecting' : 'connected',
        accountName: '@molty_bot',
        names: _of(channelId).names,
        unclaimed: [
          if (this.settings[channelId]
              case {'allow_from': final List<Object?> people}
              when this.settings[channelId]?['owners'] == null)
            for (final id in people) '$id',
        ],
      ),
    );
    return _of(channelId);
  }

  /// The groups that every messenger is in.
  List<ChannelGroup> groups = const [];

  @override
  Future<List<ChannelGroup>> groupsOf(String channelId) async {
    await _calls.check('groups of $channelId');
    return groups;
  }

  /// What was asked for last in [link], and the steps a test sends into it.
  LinkRequest? linkAsked;
  StreamController<ChannelLinkStep>? linking;

  @override
  Stream<ChannelLinkStep> link(
    String channelId,
    LinkRequest request, {
    Map<String, Object?> settings = const {},
  }) {
    late final StreamController<ChannelLinkStep> steps;
    steps = StreamController(
      onListen: () async {
        linkAsked = request;
        try {
          await _calls.check('link $channelId ${settings['mode']}');
        } on Object catch (error, stack) {
          steps.addError(error, stack);
        }
      },
      onCancel: () => _calls.check('stop linking'),
    );
    linking = steps;
    return steps.stream.map((step) {
      if (step case ChannelLinked(:final accountId)) {
        this.settings[channelId] = {
          ...?this.settings[channelId],
          ...settings,
          'account': accountId,
          'owners': ['self', '$accountId@s.whatsapp.net'],
          'dm_policy': settings['mode'] == 'number' ? 'ask' : 'allowlist',
          'read_receipts': true,
          'sign_answers': true,
        };
        put(
          ChannelView(
            id: channelId,
            name: _of(channelId).name,
            isConfigured: true,
            isEnabled: true,
            state: 'connected',
            accountName: '+$accountId',
          ),
        );
      }
      return step;
    });
  }

  @override
  Future<void> setEnabled(String channelId, {required bool enabled}) async {
    await _calls.check('$channelId $enabled');
    final old = _of(channelId);
    put(
      ChannelView(
        id: old.id,
        name: old.name,
        isConfigured: old.isConfigured,
        isEnabled: enabled,
        state: enabled ? 'connected' : 'off',
        accountName: old.accountName,
      ),
    );
  }

  @override
  Future<void> remove(String channelId) async {
    await _calls.check('remove $channelId');
    settings.remove(channelId);
    put(
      ChannelView(
        id: channelId,
        name: _of(channelId).name,
        isConfigured: false,
        isEnabled: false,
        state: 'off',
      ),
    );
  }

  /// What [ownerCode] gives.
  String code = 'AAAAAAAAAAAAAAAAAAAA-_';

  @override
  Future<String> ownerCode(String channelId) async {
    await _calls.check('owner code of $channelId');
    return code;
  }

  @override
  Future<void> decide(
    String requestId, {
    required bool allow,
    bool? isOwner,
  }) async {
    await _calls.check(
      'sender $requestId $allow${switch (isOwner) {
        true => ' me',
        false => ' other',
        null => '',
      }}',
    );
    final decided = requests.value.where((it) => it.id == requestId).first;
    if (isOwner ?? false) {
      final before = settings[decided.channel] ?? const {};
      settings[decided.channel] = {
        ...before,
        'owners': [
          if (before['owners'] case final List<Object?> owners) ...owners,
          decided.senderId,
        ],
      };
      final old = _of(decided.channel);
      put(
        ChannelView(
          id: old.id,
          name: old.name,
          isConfigured: old.isConfigured,
          isEnabled: old.isEnabled,
          state: old.state,
          accountName: old.accountName,
        ),
      );
    }
    requests.value = [
      for (final request in requests.value)
        if (request.id != requestId) request,
    ];
  }
}

final class FakeMail implements Mail {
  FakeMail(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<List<MailAccount>> all = LiveValue(const []);

  /// What was entered last.
  MailSignUp? entered;

  /// What is wrong with the next account that is connected or checked.
  MailFault? fault;

  @override
  bool offersGoogle = false;

  /// What Google's page ends with. Null is closing it.
  String? googleAddress;

  @override
  Future<MailAccount?> signInWithGoogle({String name = ''}) async {
    await _calls.check('sign in with Google');
    _throwFault();
    final address = googleAddress;
    if (address == null) return null;
    final gmail = providerOf(address)!;
    final account = MailAccount(
      id: address.replaceAll(RegExp('[^a-z0-9]+'), '-'),
      address: address,
      name: name,
      imap: gmail.imap!,
      smtp: gmail.smtp!,
      hasPassword: true,
      signsInWithGoogle: true,
    );
    all.value = [
      for (final other in all.value)
        if (other.id != account.id) other,
      account,
    ];
    return account;
  }

  void _throwFault() {
    if (fault case final fault?) {
      throw Trouble(
        TroubleKind.refusedByMachine,
        detail: fault.says,
        reason: MailTrouble.reasonOf(fault),
        reasonDetails: MailTrouble.detailsOf(fault),
      );
    }
  }

  @override
  Future<MailAccount> connect(MailSignUp entered) async {
    this.entered = entered;
    await _calls.check('connect mail ${entered.address}');
    _throwFault();
    final provider = providerOf(entered.address);
    final account = MailAccount(
      id: entered.address.replaceAll(RegExp('[^a-z0-9]+'), '-'),
      address: entered.address,
      name: entered.name,
      imap:
          entered.imap ??
          provider?.imap ??
          MailServer.at('imap.example.com', 993),
      smtp:
          entered.smtp ??
          provider?.smtp ??
          MailServer.at('smtp.example.com', 465),
      hasPassword: true,
    );
    all.value = [
      for (final other in all.value)
        if (other.id != account.id) other,
      account,
    ];
    return account;
  }

  @override
  Future<void> rename(String id, String name) =>
      _calls.check('rename mail $id $name');

  @override
  Future<void> check(String id) async {
    await _calls.check('check mail $id');
    _throwFault();
  }

  @override
  Future<void> remove(String id) async {
    await _calls.check('remove mail $id');
    all.value = [
      for (final account in all.value)
        if (account.id != id) account,
    ];
  }
}

final class FakeServices implements Services {
  FakeServices(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<List<McpServer>> all = LiveValue(const []);

  /// By the name of the service.
  final Map<String, List<ToolDescriptor>> tools = {};

  @override
  Future<List<ToolDescriptor>> toolsOf(String name) async =>
      tools[name] ?? const [];

  /// The sign-in that is under way. A test ends it with [endSignIn].
  StreamController<ServiceStep>? signingIn;
  McpServer? _signsIn;

  @override
  Stream<ServiceStep> signIn(McpServer service) {
    _calls.all.add('sign in at ${service.name}');
    _signsIn = service;
    final steps = signingIn = StreamController(
      onCancel: () => _calls.all.add('sign-in is over'),
    );
    return steps.stream;
  }

  /// The page of the service is open.
  void showPage({String? code}) =>
      signingIn!.add(ServiceInBrowser(signInAt(_signsIn!, code: code)));

  static ServiceSignIn signInAt(McpServer service, {String? code}) =>
      ServiceSignIn(
        code: code,
        id: 'sign-in-${service.name}',
        server: service,
        page: Uri.https('example.com', '/authorize'),
        expiresAt: DateTime.utc(2026, 7, 18, 12),
      );

  /// The user has signed in, or [trouble] has come.
  void endSignIn([
    Trouble? trouble,
    McpConnectionState state = McpConnectionState.ready,
  ]) {
    if (trouble != null) {
      signingIn!.addError(trouble);
    } else {
      final done = _put(
        _signsIn!.copyWith(
          state: state,
          signIn: McpSignIn.active,
          toolCount: 7,
        ),
      );
      signingIn!.add(ServiceSignedIn(done));
    }
    unawaited(signingIn!.close());
  }

  @override
  Future<void> openPage(ServiceSignIn signIn) =>
      _calls.check('open page of ${signIn.server.name}');

  @override
  Future<void> endedAt(String signInId, Uri address) =>
      _calls.check('$signInId ended at $address');

  @override
  final LiveValue<ServiceSignIn?> asked = LiveValue(null);

  @override
  Future<void> cancelSignIn(String signInId) async {
    await _calls.check('cancel $signInId');
    asked.value = null;
  }

  @override
  Future<McpServer> removeCredential(String name) async {
    await _calls.check('remove credential $name');
    final old = all.value.firstWhere((service) => service.name == name);
    final next = old.copyWith(
      hasCredential: false,
      signIn: McpSignIn.none,
      state: old.signIn == McpSignIn.none
          ? null
          : McpConnectionState.needsLogin,
    );
    all.value = [
      for (final service in all.value) service.name == name ? next : service,
    ];
    return next;
  }

  @override
  Future<McpServer> save(
    McpServer service, {
    String? credential,
    Map<String, String> headers = const {},
  }) async {
    await _calls.check('save ${service.name}');
    final old = all.value
        .where((other) => other.name == service.name)
        .firstOrNull;
    // What is stored belongs to one host.
    final stays = old?.url?.origin == service.url?.origin ? old : null;
    return _put(
      service.copyWith(
        hasCredential: credential != null || (stays?.hasCredential ?? false),
        headers: {...?stays?.headers, ...headers.keys}
          ..removeWhere((name) => headers[name] == ''),
        state: service.isEnabled
            ? McpConnectionState.ready
            : McpConnectionState.off,
        toolCount: 7,
      ),
    );
  }

  McpServer _put(McpServer saved) {
    all.value = [
      for (final other in all.value)
        if (other.name != saved.name) other,
      saved,
    ];
    return saved;
  }

  /// What was given for the variables, by the name of the service.
  final Map<String, Map<String, String>> values = {};

  /// How a program is doing right after it was allowed.
  McpConnectionState programState = McpConnectionState.connecting;

  @override
  Future<McpServer> saveProgram(
    McpServer service, {
    Map<String, String> values = const {},
  }) async {
    await _calls.check('allow ${service.name}');
    final all = this.values[service.name] = {
      ...?this.values[service.name],
      ...values,
    };
    final program = service.program!;
    return _put(
      service.copyWith(
        program: McpProgram(
          command: program.command,
          arguments: program.arguments,
          variables: program.variables,
          missing: program.variables.difference({
            for (final MapEntry(:key, :value) in all.entries)
              if (value.isNotEmpty) key,
          }),
          workspaceOf: program.workspaceOf,
        ),
        hasCredential: all.isNotEmpty,
        state: programState,
        step: () => McpStep.starting,
      ),
    );
  }

  /// By the name of the service.
  final Map<String, String> outputs = {};

  @override
  Future<String> outputOf(String name) async => outputs[name] ?? '';

  @override
  Future<void> remove(String name) async {
    await _calls.check('remove $name');
    all.value = [
      for (final service in all.value)
        if (service.name != name) service,
    ];
  }

  @override
  Future<McpServer> reconnect(String name) async {
    await _calls.check('reconnect $name');
    return save(all.value.firstWhere((service) => service.name == name));
  }
}

final class FakeWebSearch implements WebSearch {
  FakeWebSearch(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<WebSearchState> state = LiveValue(const WebSearchState());

  /// How many results [tryOut] finds.
  int results = 5;

  void _set({
    SearchService? chosen,
    Set<SearchService>? withKey,
    Uri? Function()? server,
  }) => state.value = WebSearchState(
    chosen: chosen ?? state.value.chosen,
    withKey: withKey ?? state.value.withKey,
    server: server == null ? state.value.server : server(),
  );

  @override
  Future<void> choose(SearchService service) async {
    await _calls.check('search with ${service.id}');
    _set(chosen: service);
  }

  @override
  Future<void> setKey(SearchService service, String key) async {
    await _calls.check('search key ${service.id}');
    _set(withKey: {...state.value.withKey, service});
  }

  @override
  Future<void> removeKey(SearchService service) async {
    await _calls.check('remove search key ${service.id}');
    _set(withKey: {...state.value.withKey}..remove(service));
  }

  @override
  Future<void> setServer(Uri? address) async {
    await _calls.check('search server $address');
    _set(server: () => address);
  }

  @override
  Future<int> tryOut(String word) async {
    await _calls.check('try the search');
    return results;
  }
}

final class FakeShellCommands implements ShellCommands {
  FakeShellCommands(this._calls);

  final CallLog _calls;
  final Map<String, List<RunningCommand>> _running = {};
  final StreamController<String> _changes = StreamController.broadcast();

  /// The agent now waits for [commands] in the chat.
  void set(String chatId, List<RunningCommand> commands) {
    _running[chatId] = commands;
    _changes.add(chatId);
  }

  @override
  Stream<List<RunningCommand>> running(String chatId) async* {
    yield _running[chatId] ?? const [];
    await for (final changed in _changes.stream) {
      if (changed == chatId) yield _running[chatId] ?? const [];
    }
  }

  @override
  Future<void> stop(String id) => _calls.check('stop $id');

  @override
  Future<void> type(String id, String text) => _calls.check('type $id $text');

  @override
  Future<void> endInput(String id) => _calls.check('end input $id');
}

final class FakeTriggers implements PhoneTriggers {
  FakeTriggers(this._calls);

  final CallLog _calls;
  int _keys = 0;

  @override
  late final FakePlacePermission places = FakePlacePermission(_calls);

  @override
  Future<String> newKey(String routineId) async {
    await _calls.check('new key for $routineId');
    return 'key-${++_keys}-of-$routineId';
  }
}

final class FakeChatReminders implements ChatReminders {
  FakeChatReminders(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<List<ChatReminder>> all = LiveValue(const []);

  @override
  Future<void> forget(String id) async {
    await _calls.check('forget $id');
    all.value = [
      for (final reminder in all.value)
        if (reminder.id != id) reminder,
    ];
  }
}

final class FakePlacePermission implements PlacePermission {
  FakePlacePermission(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<PlaceAccess> access = LiveValue(PlaceAccess.granted);

  /// What the user answers.
  PlaceAccess answer = PlaceAccess.granted;

  @override
  Future<PlaceAccess> ask() async {
    await _calls.check('ask for places');
    return access.value = answer;
  }
}

final class FakeMediaWork implements MediaWork {
  FakeMediaWork(this._calls);

  final CallLog _calls;
  final Map<MediaTask, LiveValue<MediaSetup>> _setups = {
    for (final task in MediaTask.values) task: LiveValue(const MediaSetup()),
  };

  @override
  LiveValue<MediaSetup> of(MediaTask task) => _setups[task]!;

  @override
  Future<void> choose(
    MediaTask task,
    MediaChoice choice, {
    String? model,
  }) async {
    await _calls.check(
      '${task.name} by ${choice.id}${model == null ? '' : ' with $model'}',
    );
    final now = of(task).value;
    of(task).value = MediaSetup(
      chosen: choice,
      offers: now.offers,
      inUse: switch (choice) {
        MediaChoice.automatic => now.offers.firstOrNull,
        _ =>
          now
              .offersOf(choice.id)
              .where((offer) => model == null || offer.id == model)
              .firstOrNull,
      },
      providers: now.providers,
      servers: now.servers,
      hasPhone: now.hasPhone,
    );
  }
}

final class FakeConnections implements Connections {
  FakeConnections(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<GatewayStatus> status = LiveValue(
    const GatewayStatus(reach: GatewayReach.loopback),
  );

  @override
  final LiveValue<List<ClientRecord>> clients = LiveValue(const []);

  @override
  final LiveValue<Set<String>> online = LiveValue(const {});

  @override
  final LiveValue<List<SignInRequest>> signIns = LiveValue(const []);

  @override
  final LiveValue<List<PairingRequest>> pairings = LiveValue(const []);

  @override
  final LiveValue<List<NodeSummary>> helpers = LiveValue(const []);

  /// The number that the other screen shows.
  String signInNumber = '42';
  Completer<ClientRecord> codeUsed = Completer();

  /// Holds the end of [revoke], after the client has left the list.
  Completer<void>? revoking;
  int _count = 0;

  @override
  Future<void> setReach(GatewayReach reach) async {
    await _calls.check('reach ${reach.name}');
    status.value = GatewayStatus(
      reach: reach,
      ports: status.value.ports,
      networks: status.value.networks,
    );
  }

  @override
  Future<bool> approveSignIn(
    String requestId,
    String number, {
    bool canApprove = true,
    bool canAdminister = false,
  }) async {
    await _calls.check('approve $requestId $number $canApprove $canAdminister');
    signIns.value = [
      for (final request in signIns.value)
        if (request.id != requestId) request,
    ];
    return number == signInNumber;
  }

  @override
  Future<void> denySignIn(String requestId) async {
    await _calls.check('deny $requestId');
    signIns.value = [
      for (final request in signIns.value)
        if (request.id != requestId) request,
    ];
  }

  @override
  Future<void> decidePairing(
    String requestId, {
    required bool allow,
    bool? canApprove,
    bool? canAdminister,
  }) async {
    final powers = [?canApprove, ?canAdminister].map((power) => ' $power');
    await _calls.check('pairing $requestId $allow${powers.join()}');
    pairings.value = [
      for (final request in pairings.value)
        if (request.id != requestId) request,
    ];
  }

  @override
  Future<void> decideHelper(String requestId, {required bool allow}) async {
    await _calls.check('helper $requestId $allow');
    helpers.value = [
      for (final helper in helpers.value)
        if (helper.pendingRequestId != requestId) helper,
    ];
  }

  @override
  Future<void> allowHelper(
    String nodeId,
    String command, {
    required bool isAllowed,
  }) async {
    await _calls.check('allow helper $nodeId $command $isAllowed');
    helpers.value = [
      for (final helper in helpers.value)
        NodeSummary(
          nodeId: helper.nodeId,
          name: helper.name,
          platform: helper.platform,
          isConnected: helper.isConnected,
          commands: helper.commands,
          approvedAt: helper.approvedAt,
          sensitive: {
            for (final MapEntry(:key, :value) in helper.sensitive.entries)
              key: key == command ? isAllowed : value,
          },
        ),
    ];
  }

  @override
  Future<void> removeHelper(String nodeId) async {
    await _calls.check('remove helper $nodeId');
    helpers.value = [
      for (final helper in helpers.value)
        if (helper.nodeId != nodeId) helper,
    ];
  }

  @override
  Future<AccessKey> createKey(
    String label, {
    bool isForAgent = false,
    bool canApprove = true,
    bool canAdminister = false,
  }) async {
    await _calls.check('key $label');
    final client = ClientRecord(
      id: 'key-${++_count}',
      kind: isForAgent ? ClientKind.peerKey : ClientKind.accessKey,
      label: label,
      createdAt: DateTime(2026, 3, 18),
      canApprove: canApprove,
      canAdminister: canAdminister,
    );
    clients.value = [...clients.value, client];
    return AccessKey(
      client: client,
      key: 'fc_q8Zt5yT2mB7wLr0VxN4eKdJ1uHsA6cPf$_count',
    );
  }

  @override
  Future<AccessKey> renewKey(String clientId) async {
    await _calls.check('renew $clientId');
    return AccessKey(
      client: clients.value.firstWhere((client) => client.id == clientId),
      key: 'fc_renewed${++_count}',
    );
  }

  @override
  Future<SetupCodeView> createSetupCode() async {
    await _calls.check('setup code');
    return SetupCodeView(
      text: 'oc-pair://eyJ1cmwiOiJ3czovLzE5Mi4xNjguMS4yMzoxODc4OSJ9',
      expiresAt: DateTime(2026, 3, 18, 9, 51),
      used: codeUsed.future,
    );
  }

  void _change(String id, ClientRecord Function(ClientRecord old) change) =>
      clients.value = [
        for (final client in clients.value)
          client.id == id ? change(client) : client,
      ];

  @override
  Future<void> rename(String clientId, String name) async {
    await _calls.check('rename $clientId $name');
    _change(clientId, (old) => _copy(old, label: name));
  }

  @override
  Future<void> setPowers(
    String clientId, {
    required bool canApprove,
    required bool canAdminister,
  }) async {
    await _calls.check('powers $clientId $canApprove $canAdminister');
    _change(
      clientId,
      (old) => _copy(old, canApprove: canApprove, canAdminister: canAdminister),
    );
  }

  static ClientRecord _copy(
    ClientRecord old, {
    String? label,
    bool? canApprove,
    bool? canAdminister,
  }) => ClientRecord(
    id: old.id,
    kind: old.kind,
    label: label ?? old.label,
    createdAt: old.createdAt,
    canApprove: canApprove ?? old.canApprove,
    canAdminister: canAdminister ?? old.canAdminister,
    lastUsedAt: old.lastUsedAt,
    address: old.address,
    app: old.app,
    device: old.device,
  );

  @override
  Future<void> revoke(String clientId) async {
    await _calls.check('revoke $clientId');
    clients.value = [
      for (final client in clients.value)
        if (client.id != clientId) client,
    ];
    await revoking?.future;
  }
}

final class FakePhoneSettings implements PhoneSettings {
  FakePhoneSettings(this._calls);

  final CallLog _calls;
  final Map<String, Object?> _values = {
    'gateway.enabled': true,
    'gateway.port': 9120,
    'gateway.openclaw_port': 18789,
  };

  @override
  final LiveValue<ConfigSnapshot> all = LiveValue(
    const ConfigSnapshot(values: {}, hash: '0'),
  );

  @override
  Object? operator [](String path) => _values[path];

  /// As when it is changed elsewhere: the pages that are open hear of it.
  void operator []=(String path, Object? value) {
    _values[path] = value;
    onChanged?.call();
    all.value = ConfigSnapshot(values: {..._values}, hash: '$path=$value');
  }

  void Function()? onChanged;

  /// As the runtime has it in the language of the app.
  Phrases say = const Phrases();

  @override
  Future<Map<String, Object?>> schema() async => configSchemaIn(say);

  @override
  Future<void> set(String path, Object? value) async {
    await _calls.check('set $path $value');
    this[path] = value;
  }
}

final class FakeStorage implements Storage {
  FakeStorage(this._calls);

  final CallLog _calls;

  @override
  final LiveValue<DataState> data = LiveValue(const DataState());

  @override
  final LiveValue<DateTime?> oldVersionKeptUntil = LiveValue(null);

  /// Whether the user has made space, which [lookForSpace] finds out.
  bool hasSpaceAgain = false;

  @override
  Future<DataState> lookForSpace() async {
    await _calls.check('look for space');
    if (hasSpaceAgain) {
      data.value = DataState(damagedCopy: data.value.damagedCopy);
    }
    return data.value;
  }

  @override
  Future<void> deleteDamagedCopy() async {
    await _calls.check('delete damaged copy');
    data.value = DataState(isFull: data.value.isFull);
  }

  StorageFacts sizes = const StorageFacts(
    chats: 14 << 20,
    files: 58 << 20,
    media: 131 << 20,
    linux: 212 << 20,
    trash: 3 << 20,
  );
  List<TrashItem> thrownAway = [];
  List<UsageRow> rows = [
    for (var day = 18; day > 11; day--)
      UsageRow(
        day: '2026-03-$day',
        agentId: 'default',
        model: const ModelRef('anthropic', 'claude-sonnet-5-6'),
        source: 'app',
        usage: LlmUsage(input: 40000 + day * 1700, output: 5000 + day * 210),
        costUsd: 0.18 + day / 100,
      ),
  ];

  @override
  Future<StorageFacts> facts() async => _read(sizes);

  @override
  Future<List<TrashItem>> trash() async {
    if (trashTrouble case final trouble?) throw trouble;
    return _read([...thrownAway]);
  }

  /// Thrown by a look into the trash, which only agents that work can show.
  Trouble? trashTrouble;

  /// Thrown by every look at what is stored or used, until set back to null.
  Trouble? readTrouble;

  T _read<T>(T value) {
    if (readTrouble case final trouble?) throw trouble;
    return value;
  }

  @override
  Future<void> restore(String trashId) async {
    await _calls.check('restore $trashId');
    thrownAway.removeWhere((item) => item.id == trashId);
    _putBack.remove(trashId)?.call();
  }

  final Map<String, void Function()> _putBack = {};

  int _thrown = 0;

  String throwAway(TrashKind kind, String name, void Function() putBack) {
    final id = '${kind.name}-$name-${++_thrown}';
    final now = DateTime(2026, 3, 18, 9, 41);
    thrownAway = [
      TrashItem(
        id: id,
        kind: kind,
        name: name,
        deletedAt: now,
        goneAt: now.add(const Duration(days: 30)),
      ),
      ...thrownAway,
    ];
    _putBack[id] = putBack;
    return id;
  }

  @override
  Future<void> emptyTrash() async {
    await _calls.check('empty trash');
    thrownAway = [];
  }

  @override
  Stream<StorageProgress> backUp({String? password}) async* {
    await _calls.check('back up ${password == null ? 'open' : 'locked'}');
    yield const StorageProgress(0.4);
    yield StorageProgress(
      1,
      path: '/tmp/flutterclaw.backup',
      hasDamagedChats: hasDamagedChats,
    );
  }

  /// Whether a backup finds that the chats are damaged.
  bool hasDamagedChats = false;

  /// Whether the chosen backup is encrypted.
  bool isBackupLocked = false;

  @override
  Future<bool> needsPassword(String path) async => _read(isBackupLocked);

  @override
  Stream<StorageProgress> bringBack(String path, {String? password}) async* {
    await _calls.check('bring back $path');
    yield const StorageProgress(0.4);
    yield const StorageProgress(1);
  }

  @override
  Stream<StorageProgress> moveInOldVersion() async* {
    await _calls.check('move in the old version');
    yield const StorageProgress(0.4);
    yield const StorageProgress(1);
  }

  /// Whether the saved sign-ins of version 1 can be taken over.
  bool canTakeSignIns = true;

  @override
  Future<bool> deleteOldVersion() async {
    await _calls.check('delete old version');
    return canTakeSignIns;
  }

  @override
  Future<void> eraseEverything() => _calls.check('erase everything');

  @override
  Future<List<UsageRow>> usage({
    required DateTime since,
    String? agentId,
  }) async => _read([
    for (final row in rows)
      if ((agentId == null || row.agentId == agentId) &&
          !DateTime.parse(row.day)
              .isBefore(DateTime(since.year, since.month, since.day)))
        row,
  ]);
}
