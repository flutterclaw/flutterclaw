import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_llm/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/src/engine/call/local_calls.dart';
import 'package:fc_runtime/src/engine/interactions.dart';
import 'package:fc_runtime/src/engine/parts.dart';
import 'package:fc_runtime/src/engine/prompts.dart';
import 'package:fc_runtime/src/engine/sessions.dart';
import 'package:fc_runtime/src/engine/subagents.dart';
import 'package:fc_runtime/src/kernel/kernel.dart';
import 'package:fc_runtime/src/services/files/local_storage.dart';
import 'package:fc_runtime/src/services/media/local_media.dart';
import 'package:fc_runtime/src/store/state_store.dart';
import 'package:fc_runtime/testing.dart';
import 'package:http/http.dart' show Response;
import 'package:http/testing.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'fakes.dart';

export 'package:fc_core/fc_core.dart';
export 'package:fc_llm/fc_llm.dart';
export 'package:fc_llm/testing.dart' show FakeCatalog, FakeLlm, ScriptedReply;
export 'package:fc_runtime/fc_runtime.dart';
export 'package:fc_runtime/testing.dart' show FakeTool;
export 'package:test/test.dart';

export 'fakes.dart';

const EngineTimings _fast = EngineTimings(
  emptyAnswerRetries: [Duration.zero, Duration.zero, Duration.zero],
  leaseRetry: Duration(milliseconds: 1),
  summarySilence: Duration(seconds: 5),
  summaryTotal: Duration(seconds: 5),
  memoryTotal: Duration(seconds: 5),
  memoryGrace: Duration(milliseconds: 20),
  titleTotal: Duration(seconds: 5),
);

/// The turn engine with everything around it made of fakes.
final class TestEngine {
  TestEngine._(
    this.store, {
    FakeLlm? llm,
    ManualClock? clock,
    int seed = 1,
    String home = '/data',
  }) : llm = llm ?? FakeLlm(),
       clock = clock ?? ManualClock() {
    kernel = Kernel(
      identity: RuntimeIdentity(
        installId: 'install',
        instanceId: 'instance',
        authorityEpoch: store.meta
            .beginEpoch(instanceId: 'instance', now: this.clock.now())
            .epoch,
        version: '2.0.0',
        startedAt: this.clock.now(),
        home: home,
      ),
      store: store,
      host: host,
      http: MockClient((_) async => Response('', 500)),
      clock: this.clock,
      random: Random(seed),
    );
    kernel
      ..agents = agents
      ..models = models
      ..config = config
      ..storage = LocalStorage(kernel)
      ..promptSources = sources
      ..llm = this.llm
      ..toolBox = toolBox = FakeToolBox(kernel)
      ..deliveries = ledger = FakeLedger(kernel)
      ..sessions = sessions = LocalSessions(kernel)
      ..prompts = prompts = LocalPrompts(kernel)
      ..subagents = subagents = LocalSubagents(kernel)
      ..calls = LocalCalls(kernel)
      ..media = LocalMedia(kernel);
    interactions = LocalInteractions(kernel);
    kernel
      ..interactions = interactions
      ..gate = interactions;
    prompts.timings = _fast;
    kernel.events.stream.listen(events.add);
  }

  /// An engine that runs. Its database lives in memory, or in [home].
  factory TestEngine({
    FakeLlm? llm,
    List<FakeTool> tools = const [],
    String? home,
    ManualClock? clock,
    bool isStarted = true,
    int seed = 1,
  }) {
    final engine = TestEngine._(
      home == null ? StateStore.memory() : StateStore.open(home),
      llm: llm,
      clock: clock,
      seed: seed,
      home: home ?? '/data',
    );
    engine.toolBox.tools.addAll(tools);
    if (isStarted) engine.prompts.start();
    addTearDown(engine.close);
    final logs = Logger.root.onRecord.listen(
      (record) => printOnFailure(
        '${record.loggerName} ${record.message} '
        '${record.error ?? ''}\n${record.stackTrace ?? ''}',
      ),
    );
    addTearDown(logs.cancel);
    return engine;
  }

  /// What waits for the messengers.
  List<String> get messagesToSend => [
    for (final delivery in store.deliveries.open) delivery.message.text,
  ];

  final StateStore store;
  final FakeLlm llm;
  final ManualClock clock;
  final TestHost host = TestHost();
  final FakeAgents agents = FakeAgents(
    AgentProfile(
      id: 'default',
      name: 'Nova',
      home: '/data/agents/default',
      workspace: '/data/agents/default/workspace',
      createdAt: DateTime.utc(2027),
      isDefault: true,
    ),
  );
  final FakeModels models = FakeModels();
  final FakeConfig config = FakeConfig();
  final FakeSources sources = FakeSources();
  late final Kernel kernel;
  late final FakeToolBox toolBox;
  late final FakeLedger ledger;
  late final LocalSessions sessions;
  late final LocalPrompts prompts;
  late final LocalInteractions interactions;
  late final LocalSubagents subagents;

  /// Everything the runtime announced.
  final List<RuntimeEvent> events = [];
  int _requests = 0;
  bool _isClosed = false;

  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await prompts.stop(Duration.zero);
    await kernel.events.close();
    store.close();
  }

  /// A session with a title, so that no request is spent on one.
  Future<SessionRecord> newSession({
    String? title = 'Test',
    String source = SessionSource.app,
    String? key,
    ModelRef? model,
    int? maxTurns,
    String? contactName,
    String? chatId,
    String? chatType,
    Principal by = Principal.owner,
  }) => sessions.create(
    NewSession(
      requestId: 'session-${_requests++}',
      title: title,
      source: source,
      key: key,
      model: model,
      maxTurns: maxTurns,
      contactName: contactName,
      chatId: chatId,
      chatType: chatType,
    ),
    by: by,
  );

  Future<Admission> submit(
    String sessionId,
    String text, {
    Principal by = Principal.owner,
    String? submissionId,
    DeliveryTarget? deliver,
    bool isHidden = false,
    String? interruptAdmissionId,
    List<Attachment> attachments = const [],
    String? authorName,
  }) => prompts.submit(
    PromptSubmission(
      sessionId: sessionId,
      submissionId: submissionId ?? 'submission-${_requests++}',
      text: text,
      deliver: deliver,
      isHidden: isHidden,
      interruptAdmissionId: interruptAdmissionId,
      attachments: attachments,
      authorName: authorName,
    ),
    by: by,
  );

  /// Submits [text] and waits for the end of its turn.
  Future<TurnCompleted> ask(
    String sessionId,
    String text, {
    Principal by = Principal.owner,
    DeliveryTarget? deliver,
    bool isHidden = false,
    List<Attachment> attachments = const [],
  }) async {
    final admission = await submit(
      sessionId,
      text,
      by: by,
      deliver: deliver,
      isHidden: isHidden,
      attachments: attachments,
    );
    final end = await turnEnd(admission.id);
    await settled();
    return end;
  }

  Future<TurnCompleted> turnEnd(String admissionId) async =>
      _ended(admissionId) ?? await kernel.events.turnOf(admissionId);

  TurnCompleted? _ended(String admissionId) => events
      .whereType<TurnCompleted>()
      .where((event) => event.admissionId == admissionId)
      .firstOrNull;

  /// Lets everything run that does not wait for something else.
  Future<void> settled() async {
    for (var i = 0; i < 20; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  /// Waits until [condition] holds. The limit is far above what is ever needed,
  /// so that a busy computer fails no test.
  Future<void> until(bool Function() condition, {String? reason}) async {
    final watch = Stopwatch()..start();
    while (watch.elapsedMilliseconds < 20000) {
      if (condition()) return;
      await Future<void>.delayed(Duration.zero);
    }
    fail('It never happened: ${reason ?? 'the condition'}');
  }

  /// The visible conversation, as `role: text`.
  List<String> transcript(String sessionId) => [
    for (final message
        in sessions
            .messages(sessionId, const MessageQuery(limit: 1000))
            .messages)
      if (message.displayKind != 'hidden')
        '${message.displayKind ?? message.role}: ${message.text}',
  ];

  /// What the latest request told the model, as `role: text`.
  List<String> get lastMessages => messagesOf(llm.requests.last);

  int count<T extends RuntimeEvent>() => events.whereType<T>().length;
}

/// The messages of [request] without the parts that change with the time.
List<String> messagesOf(LlmRequest request) => [
  for (final message in request.messages)
    '${message.role.name}: ${[
      for (final part in message.parts) ...switch (part) {
          TextPart(:final text) => [text],
          ToolCallPart(:final name, :final argumentsJson) => ['<$name $argumentsJson>'],
          ToolResultPart(:final parts) => [for (final p in parts.whereType<TextPart>()) p.text],
          MediaPart() => ['<media>'],
        },
    ].join('|')}',
];

const Attachment photo = Attachment(
  id: 'photo',
  name: 'photo.jpg',
  mimeType: 'image/jpeg',
  blob: BlobRef(path: '/data/blobs/ab/abc', sha256: 'abc', bytes: 3),
);

/// Copies the database of a running engine, as it would be found after the
/// process was killed at this moment.
String crashImage(String home, String name) {
  final copy = Directory('${Directory(home).parent.path}/$name')
    ..createSync(recursive: true);
  for (final suffix in const ['', '-wal']) {
    final file = File('$home/state.db$suffix');
    if (file.existsSync()) file.copySync('${copy.path}/state.db$suffix');
  }
  return copy.path;
}

/// A directory that is deleted after the test.
String newHome() {
  final directory = Directory.systemTemp.createTempSync('fc_engine');
  addTearDown(() => directory.deleteSync(recursive: true));
  return (Directory('${directory.path}/home')..createSync()).path;
}

/// Checks what every provider demands of a history: it starts with the user,
/// and every call is answered exactly once, right after it, in order.
void expectValid(List<LlmMessage> messages) {
  expect(messages, isNotEmpty);
  expect(messages.first.role, LlmRole.user);
  var open = <String>[];
  for (final message in messages) {
    expect(message.parts, isNotEmpty, reason: 'An empty message');
    for (final part in message.parts) {
      switch (part) {
        case ToolCallPart(:final id):
          expect(message.role, LlmRole.assistant);
          open.add(id);
        case ToolResultPart(:final callId):
          expect(message.role, LlmRole.tool);
          expect(open.firstOrNull, callId, reason: 'Results out of order');
          open = open.sublist(1);
        case TextPart(:final text):
          // An empty piece is only there for the state that belongs to it.
          if (message.replay == null) expect(text, isNotEmpty);
          if (message.role != LlmRole.assistant) {
            expect(open, isEmpty, reason: 'A call without a result');
          }
        case MediaPart():
          break;
      }
    }
  }
  expect(open, isEmpty, reason: 'A call without a result');
}
