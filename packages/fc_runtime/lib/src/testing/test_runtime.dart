import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_mail/fc_mail.dart' show MailNetwork;
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import '../api/event.dart';
import '../api/principal.dart';
import '../api/prompt.dart';
import '../api/session.dart';
import '../engine/parts.dart';
import '../engine/prompts.dart';
import '../local_runtime.dart';
import 'fake_host.dart';
import 'scripted_model.dart';

/// A complete [LocalRuntime] on a temporary directory, with a phone made of
/// fakes and a model that follows a script.
///
/// ```dart
/// final phone = await TestRuntime.open(tearDown: addTearDown);
/// phone.model
///   ..calls('write_file', {'path': 'a.txt', 'content': 'hi'})
///   ..says('Saved.');
/// final end = await phone.ask('Save it');
/// expect(end.text, 'Saved.');
/// ```
final class TestRuntime {
  TestRuntime._(
    this.directory,
    this.host,
    this.model,
    this._clock,
    this._httpClient,
    this._mailNetwork,
    this._seed,
  );

  /// Opens a runtime that is ready to chat: the provider `fake` is connected,
  /// unless [isConnected] is false. [config] is merged into the configuration.
  ///
  /// Pass the `addTearDown` of `package:test` as [tearDown], or call [close]
  /// yourself. Without an [httpClient], nothing the runtime itself asks of the
  /// web is answered.
  static Future<TestRuntime> open({
    void Function(Future<void> Function() body)? tearDown,
    FakeHost? host,
    ScriptedModel? model,
    Clock clock = const SystemClock(),
    http.Client? httpClient,
    MailNetwork mailNetwork = const MailNetwork(),
    JsonMap config = const {},
    bool isConnected = true,
    int seed = 1,
  }) async {
    final phone = TestRuntime._(
      Directory.systemTemp.createTempSync('fc_runtime_'),
      host ?? FakeHost(),
      model ?? ScriptedModel(),
      clock,
      httpClient ?? MockClient((_) async => http.Response('', 503)),
      mailNetwork,
      seed,
    );
    tearDown?.call(phone.close);
    await phone._start();
    if (isConnected) {
      await phone.runtime.models.connect('fake', apiKey: 'test-key');
    }
    if (config.isNotEmpty) await phone.runtime.config.patch(config);
    return phone;
  }

  /// Deleted by [close]. The data of the runtime is in [home].
  final Directory directory;
  final FakeHost host;
  final ScriptedModel model;
  final Clock _clock;
  final http.Client _httpClient;
  final MailNetwork _mailNetwork;
  int _seed;

  String get home => '${directory.path}/home';

  /// The running one. Another object after [restart] and [crash].
  LocalRuntime get runtime => _runtime;
  late LocalRuntime _runtime;

  /// What the runtime announced since it was opened, or opened again.
  final List<RuntimeEvent> events = [];
  int _requests = 0;
  bool _isOpen = false;

  Future<void> _start() async {
    _runtime = await LocalRuntime.open(
      home: home,
      host: host,
      llm: ({required providers, required credentials, required environment}) =>
          model,
      version: '2.0.0',
      httpClient: _httpClient,
      mailNetwork: _mailNetwork,
      clock: _clock,
      random: Random(_seed++),
    );
    _isOpen = true;
    events.clear();
    _runtime.events.listen(events.add);
    // Pauses that protect a provider only slow a test down.
    (kernelOf(_runtime).prompts as LocalPrompts).timings = const EngineTimings(
      emptyAnswerRetries: [Duration.zero, Duration.zero, Duration.zero],
      leaseRetry: Duration(milliseconds: 1),
    );
  }

  /// Closes the runtime and opens it again on the same data.
  Future<void> restart({Duration grace = Duration.zero}) async {
    await _runtime.close(grace: grace);
    await _start();
  }

  /// Kills the process: what comes after this moment is not on disk. Then opens
  /// the runtime again.
  Future<void> crash() async {
    final image = Directory('${directory.path}/image');
    _copy(Directory(home), image);
    await _runtime.close(grace: Duration.zero);
    Directory(home).deleteSync(recursive: true);
    image.renameSync(home);
    await _start();
  }

  static void _copy(Directory from, Directory to) {
    to.createSync(recursive: true);
    for (final entry in from.listSync(followLinks: false)) {
      final target =
          '${to.path}/${entry.uri.pathSegments.lastWhere((part) => part.isNotEmpty)}';
      switch (entry) {
        case File():
          entry.copySync(target);
        case Directory():
          _copy(entry, Directory(target));
        case Link():
          Link(target).createSync(entry.targetSync());
      }
    }
  }

  /// Closes the runtime and deletes its data. Later calls do nothing.
  Future<void> close() async {
    if (_isOpen) await _runtime.close(grace: Duration.zero);
    _isOpen = false;
    if (directory.existsSync()) directory.deleteSync(recursive: true);
  }

  /// Creates a session of the default agent.
  Future<SessionRecord> newSession({
    String? title,
    String source = SessionSource.app,
    String? key,
    String? agentId,
    Principal by = Principal.owner,
  }) => runtime.sessions.create(
    NewSession(
      requestId: 'test-session-${_requests++}',
      title: title,
      source: source,
      key: key,
      agentId: agentId,
    ),
    by: by,
  );

  /// Submits [text]. Without a [sessionId] it goes to the session used last,
  /// and to a new one the first time.
  Future<Admission> submit(
    String text, {
    String? sessionId,
    Principal by = Principal.owner,
    DeliveryTarget? deliver,
    List<Attachment> attachments = const [],
  }) async {
    final id = sessionId ?? _lastSession ?? (await newSession()).id;
    _lastSession = id;
    return runtime.prompts.submit(
      PromptSubmission(
        sessionId: id,
        submissionId: 'test-prompt-${_requests++}',
        text: text,
        deliver: deliver,
        attachments: attachments,
      ),
      by: by,
    );
  }

  /// A voice note, with a model that can write down what is said in it. The
  /// words are up to `model.media.onTranscribe`.
  Future<Attachment> voiceNote() async {
    model.media.media = const {
      MediaTask.transcribe: [
        MediaModel(
          ref: ModelRef('fake', 'hears'),
          task: MediaTask.transcribe,
          inputs: {'audio/ogg'},
        ),
      ],
    };
    final file = await runtime.media.import(
      Stream.value(const [0x4F, 0x67, 0x67, 0x53]),
      name: 'voice.ogg',
      mimeType: 'audio/ogg',
    );
    return file.asVoiceNote();
  }

  String? _lastSession;

  /// The session [submit] and [ask] used last.
  String get sessionId =>
      _lastSession ?? (throw StateError('Nothing was asked yet'));

  /// Submits [text] and waits for the end of its turn.
  Future<TurnCompleted> ask(
    String text, {
    String? sessionId,
    Principal by = Principal.owner,
    DeliveryTarget? deliver,
    List<Attachment> attachments = const [],
  }) async => endOf(
    await submit(
      text,
      sessionId: sessionId,
      by: by,
      deliver: deliver,
      attachments: attachments,
    ),
  );

  /// The end of the turn that answers [admission].
  Future<TurnCompleted> endOf(Admission admission) =>
      next<TurnCompleted>((event) => event.admissionId == admission.id);

  /// The first event of type [T] that passes [test], among those that happened
  /// already and those to come. Fails after [limit].
  Future<T> next<T extends RuntimeEvent>([
    bool Function(T event)? test,
    Duration limit = const Duration(seconds: 5),
  ]) {
    bool fits(T event) => test == null || test(event);
    for (final event in events) {
      if (event is T && fits(event)) return Future.value(event);
    }
    return runtime.events
        .where((event) => event is T)
        .cast<T>()
        .firstWhere(fits)
        .timeout(
          limit,
          onTimeout: () => throw TimeoutException('No $T came', limit),
        );
  }

  /// Waits until [condition] holds, looking again after every step the
  /// runtime makes. Fails after [limit].
  Future<void> until(
    bool Function() condition, {
    Duration limit = const Duration(seconds: 5),
  }) async {
    final watch = Stopwatch()..start();
    while (!condition()) {
      if (watch.elapsed > limit) {
        throw TimeoutException('The condition did not come true', limit);
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
  }

  /// The visible conversation as `role: text`, or `kind: text` for messages
  /// that are not plain ones.
  List<String> transcript([String? sessionId]) => [
    for (final message
        in runtime.sessions
            .messages(
              sessionId ?? this.sessionId,
              const MessageQuery(limit: 1000),
            )
            .messages)
      if (message.displayKind != 'hidden')
        '${message.displayKind ?? message.role}: '
            '${message.displayText ?? message.text}',
  ];
}
