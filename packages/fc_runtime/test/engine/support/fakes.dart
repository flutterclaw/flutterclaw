import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/kernel/ports.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/fake.dart';

const ModelRef fakeModel = ModelRef('fake', 'fake-model');

final class FakeAgents extends Fake implements AgentService {
  FakeAgents(AgentProfile agent) : agents = [agent];

  final List<AgentProfile> agents;

  @override
  List<AgentProfile> get all => agents;

  @override
  AgentProfile get defaultAgent => agents.first;

  @override
  AgentProfile? find(String id) =>
      agents.where((agent) => agent.id == id).firstOrNull;
}

final class FakeModels extends Fake implements ModelService {
  FakeModels({this.catalog = const FakeCatalog()});

  ModelCatalog catalog;
  ModelRef? model = fakeModel;

  @override
  List<ProviderView> providers = const [];

  @override
  List<ModelRef>? defaultFallbacks = [];

  @override
  List<ModelRef> standInsOf(
    AgentProfile agent,
    ModelRef model, {
    int tokens = 0,
  }) => [
    ...{...?(agent.fallbacks ?? defaultFallbacks)}..remove(model),
  ];

  @override
  ModelRef? get defaultModel => model;

  /// What the servers in the user's own network have. Others are out of reach.
  final Map<String, List<ModelInfo>> reachable = {};

  @override
  Future<List<ModelInfo>> modelsOf(
    String providerId, {
    bool refresh = false,
  }) async =>
      reachable[providerId] ??
      (throw const LlmException(LlmFailure.network, 'Out of reach.'));

  @override
  ModelRef? modelOf(AgentProfile agent) => agent.model ?? model;

  @override
  ModelInfo info(ModelRef ref) => catalog.info(ref);
}

final class FakeConfig extends Fake implements ConfigService {
  final Map<String, Object> values = {};

  @override
  Object? value(String path) => values[path];
}

final class FakeSources implements PromptSources {
  String identity = 'You are Nova, a helpful assistant.';
  String context = '';
  String memory = '';
  String skills = '';
  final Map<String, String> skillTexts = {};

  @override
  String identityOf(AgentProfile agent) => identity;

  @override
  String contextOf(AgentProfile agent, {required int maxChars}) => context;

  @override
  String memoryOf(AgentProfile agent, Principal by) =>
      by.surface == Surface.group ? '' : memory;

  @override
  String notesOf(
    AgentProfile agent,
    Principal by, {
    required Set<String> toolNames,
  }) => '';

  @override
  String skillsOf(AgentProfile agent, {required Set<String> toolNames}) =>
      skills;

  @override
  List<SkillLine> skillLinesOf(
    AgentProfile agent, {
    required Set<String> toolNames,
  }) => const [];

  @override
  String? skillText(
    AgentProfile agent,
    String name, {
    required String? workspace,
  }) => skillTexts[name];
}

/// Keeps deliveries in the store and never sends them.
final class FakeLedger extends Fake implements DeliveryLedger {
  FakeLedger(this._kernel);

  final Kernel _kernel;
  int flushes = 0;

  @override
  Delivery enqueueNow(
    OutgoingMessage message, {
    String? sessionId,
    String? admissionId,
  }) => _kernel.store.deliveries.enqueue(
    message,
    id: 'delivery-${_kernel.random.nextInt(1 << 32)}',
    sessionId: sessionId,
    admissionId: admissionId,
    now: _kernel.now,
  );

  @override
  void flush() => flushes++;
}

/// A tool box without policies: private data needs an approval, the rest runs.
final class FakeToolBox implements ToolBox {
  FakeToolBox(this._kernel);

  final Kernel _kernel;
  final List<FakeTool> tools = [];
  final List<String> forgotten = [];

  /// The context of every call that ran.
  final List<ToolContext> contexts = [];

  @override
  void keepNamedTools(CronJob job, {List<String>? before}) {}

  @override
  List<String> onCardOf(CronJob job, List<String> toolsets) => toolsets;

  FakeTool? _find(String name) =>
      tools.where((tool) => tool.name == name).firstOrNull;

  @override
  List<ToolDescriptor> offer(
    AgentProfile agent, {
    required Principal by,
    String? sessionId,
    Set<String>? toolsets,
  }) => [
    for (final tool in [...tools]..sort((a, b) => a.name.compareTo(b.name)))
      if (toolsets == null || toolsets.contains(tool.descriptor.toolset))
        tool.descriptor,
  ];

  @override
  List<ToolDescriptor> described(List<String> names) => [
    for (final name in names) ?_find(name)?.descriptor,
  ];

  @override
  ({ToolMatch? match, ToolMiss? miss, String message}) match(
    ToolCallPart call, {
    required AgentProfile agent,
    required Principal by,
  }) {
    final tool = _find(call.name);
    if (tool == null) {
      return (
        match: null,
        miss: ToolMiss.unknownTool,
        message: 'There is no tool "${call.name}".',
      );
    }
    final arguments = call.argumentsJson.trim().isEmpty
        ? const <String, Object?>{}
        : tryDecodeJsonObject(call.argumentsJson);
    if (arguments == null) {
      return (match: null, miss: ToolMiss.invalidArguments, message: 'Bad.');
    }
    return (
      match: ToolMatch(call: call, tool: tool, arguments: arguments),
      miss: null,
      message: '',
    );
  }

  @override
  bool canJoin(ToolMatch next, List<ToolMatch> running, String workspace) =>
      next.tool.descriptor.isParallelSafe &&
      running.every((match) => match.tool.descriptor.isParallelSafe);

  @override
  Future<ToolResult> execute(
    ToolMatch match,
    ToolContext context, {
    void Function()? onStart,
  }) async {
    final tool = match.tool;
    if (tool.descriptor.risk == ToolRisk.readPrivate) {
      final decision = await _kernel.gate.askApproval(
        context,
        tool: tool.descriptor,
        action: tool.describe(match.arguments, const Phrases()),
        risk: tool.descriptor.risk,
        choices: const [ApprovalChoice.once, ApprovalChoice.session],
      );
      context.cancel.throwIfCancelled();
      if (!decision.isAllowed) {
        return ToolResult.error(
          'Denied (${decision.settledBy.name}).',
          wasExecuted: false,
        );
      }
    }
    contexts.add(context);
    onStart?.call();
    try {
      return await tool.run(match.arguments, context);
    } on CancelledException {
      rethrow;
    } on Object catch (error) {
      return ToolResult.error('$error');
    }
  }

  @override
  void forgetSession(String sessionId) => forgotten.add(sessionId);

  @override
  void historyShortened(String sessionId, {required Set<String> whole}) {}
}

/// Leases that the test can refuse, and withdraw all at once.
final class TestLeases implements WorkLeases {
  final List<FakeLease> all = [];
  final Set<FakeLease> _expired = {};
  bool isRefusing = false;

  Iterable<FakeLease> get held => all.where((lease) => !lease.isReleased);

  void expireAll() {
    for (final lease in [...held]) {
      if (_expired.add(lease)) lease.expire();
    }
  }

  @override
  Future<WorkLease> acquire(WorkKind kind) async {
    if (isRefusing) throw StateError('not now');
    final lease = FakeLease(kind);
    all.add(lease);
    return lease;
  }
}

final class TestHost implements HostServices {
  final FakeHost _host = FakeHost();

  @override
  final TestLeases leases = TestLeases();

  @override
  SecretStore get secrets => _host.secrets;

  @override
  HostToolProvider get tools => _host.tools;

  @override
  ShellExecutor? get shell => null;

  @override
  SpeechSynthesis? get speechSynthesis => null;

  @override
  PhoneModel get phoneModel => _host.phoneModel;

  @override
  WakeScheduler get wakes => _host.wakes;

  @override
  PlaceWatcher get places => _host.places;

  @override
  FakeNotifier get notifier => _host.notifier;

  @override
  DeviceStatus get status => _host.status;

  set status(DeviceStatus value) => _host.status = value;

  @override
  Future<String?> transcribe(
    String path, {
    required String mimeType,
    String? language,
    CancelToken? cancel,
  }) => _host.transcribe(
    path,
    mimeType: mimeType,
    language: language,
    cancel: cancel,
  );

  set copiesPicture(List<int>? Function(String path, int maxSide)? copies) =>
      _host.copiesPicture = copies;

  List<({String path, int maxSide})> get copied => _host.copied;

  @override
  Future<Uint8List?> copyPicture(
    String path, {
    required int maxSide,
    CancelToken? cancel,
  }) => _host.copyPicture(path, maxSide: maxSide, cancel: cancel);

  @override
  Phrases get phrases => _host.phrases;

  set phrases(Phrases phrases) => _host.phrases = phrases;

  @override
  Stream<DeviceStatus> get statusChanges => _host.statusChanges;

  void update({
    bool? isForeground,
    bool? isLowPowerMode,
    int? batteryPercent,
    bool? isOnline,
    ThermalLevel? thermal,
  }) {
    final old = status;
    status = DeviceStatus(
      deviceName: old.deviceName,
      model: old.model,
      platform: old.platform,
      osVersion: old.osVersion,
      appVersion: old.appVersion,
      timeZone: old.timeZone,
      locale: old.locale,
      batteryPercent: batteryPercent ?? old.batteryPercent,
      isCharging: old.isCharging,
      isLowPowerMode: isLowPowerMode ?? old.isLowPowerMode,
      thermal: thermal ?? old.thermal,
      isOnline: isOnline ?? old.isOnline,
      isForeground: isForeground ?? old.isForeground,
    );
  }
}
