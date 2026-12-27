import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:fc_runtime/src/engine/receipt_codec.dart';

import 'support/client_view.dart';
import 'support/engine.dart';

/// Everything a person, the system and the model can do, in random order, with
/// the process killed now and then, and times when nothing can be stored.
/// Whatever happens:
///
/// - a message is sent at most once, and for the person who asked,
/// - what was confirmed is on disk, and asking for it again changes nothing,
/// - the model gets a well-formed history, which only grows at its end unless
///   somebody rewrote it,
/// - a turn ends once, and nothing of it comes after that,
/// - a client that listens sees what a client that asks sees,
/// - in the end every prompt has ended, and nothing is held.
void main() {
  group('nothing is lost, repeated or stuck, in random order', () {
    for (var seed = _firstSeed; seed < _firstSeed + _seeds; seed++) {
      test('$seed', () async {
        final world = _World(seed);
        try {
          await world.run();
        } on Object {
          printOnFailure(world.trace.join('\n'));
          rethrow;
        }
      });
    }
  });
}

/// More of them find more: `FC_SEEDS=2000 dart test ...`.
final int _seeds = int.parse(Platform.environment['FC_SEEDS'] ?? '25');
final int _firstSeed = int.parse(Platform.environment['FC_FIRST_SEED'] ?? '0');

const Principal _ana = Principal(
  id: 'telegram:7',
  surface: Surface.directMessage,
  label: 'Ana',
);

final class _World {
  _World(this.seed) : _random = Random(seed);

  final int seed;
  final Random _random;
  final List<String> trace = [];
  String _home = newHome();
  late TestEngine _engine;
  int _starts = 0;
  int _count = 0;

  /// What the current process did, or the ones before it had done when they were
  /// killed.
  List<int> _sent = [];
  Map<String, List<String>> _lastRequest = {};

  /// Prompts for which the model asked to send. It does so once.
  final Set<int> _asked = {};
  final Map<int, Principal> _by = {};
  final Set<String> _ended = {};
  Map<String, ClientView> _views = {};

  /// What this process and those before it confirmed.
  Map<int, ({String session, String admission})> _admitted = {};
  Map<String, ({SessionMutation mutation, String receipt})> _changed = {};
  bool _hasDeleted = false;
  bool _isSending = false;
  bool _isFull = false;
  bool _isCalm = false;

  bool _chance(int percent) => _random.nextInt(100) < percent;
  T _pick<T>(List<T> items) => items[_random.nextInt(items.length)];

  void _log(String line) => trace.add('$_starts| $line');

  Future<void> run() async {
    _start();
    await _create();
    for (var step = 0; step < 60; step++) {
      await _act();
      _report();
      for (var i = _random.nextInt(8); i > 0; i--) {
        await Future<void>.delayed(Duration.zero);
      }
    }
    await _calmDown();
    await _engine.close();
    _report();
    expect(_engine.host.leases.held, isEmpty);
  }

  /// The first broken promise. It is kept because the engine survives errors in
  /// tools and models, and so would swallow it.
  Object? _failure;

  void _check(void Function() body) {
    try {
      body();
    } on Object catch (error) {
      _log('FAILED $error');
      _failure ??= error;
    }
  }

  void _report() {
    if (_failure case final failure?) fail('$failure');
  }

  // The process.

  void _start() {
    final start = ++_starts;
    _isSending = false;
    _isFull = false;
    final sent = _sent = [..._sent];
    _admitted = {..._admitted};
    _changed = {..._changed};
    final lastRequest = _lastRequest = {..._lastRequest};
    FakeTool tool(String name, ToolRisk risk) => FakeTool(
      name,
      risk: risk,
      isParallelSafe: name == 'read',
      handler: (arguments, context) async {
        final id = (arguments['n']! as num).toInt();
        if (name == 'send') {
          _log('send $id');
          _check(() {
            expect(sent, isNot(contains(id)), reason: 'sent twice');
            expect(context.principal.id, _by[id]!.id);
          });
          sent.add(id);
          _isSending = true;
        }
        for (var i = _random.nextInt(4); i > 0; i--) {
          await Future<void>.delayed(Duration.zero);
        }
        if (name == 'send') _isSending = false;
        return ToolResult(text: '$name $id');
      },
    );
    final engine = _engine = TestEngine(
      home: _home,
      seed: seed * 100 + _starts,
      isStarted: false,
      tools: [
        tool('read', ToolRisk.read),
        tool('send', ToolRisk.outbound),
        tool('contacts', ToolRisk.readPrivate),
        tool('memory', ToolRisk.write),
      ],
      llm: FakeLlm(fallback: (request) => _model(request, lastRequest)),
    );
    final views = _views = <String, ClientView>{};
    engine.kernel.events.stream.listen((event) {
      if (event is TurnEvent) {
        // The process that was killed is closed later, and says so.
        final key = '$start ${event.turnId} ${event.generation}';
        _check(
          () => expect(
            _ended,
            isNot(contains(key)),
            reason: '${event.runtimeType} after the end',
          ),
        );
        if (event is TurnCompleted) _ended.add(key);
      }
      if (event is SessionMutated && _rewrites(event.receipt.change)) {
        lastRequest.remove(event.sessionId);
        views.remove(event.sessionId);
      }
      _check(() => views[event.sessionId]?.apply(event));
      if (event is! TextStreamed && event is! ReasoningStreamed) {
        _log('  ${event.runtimeType} ${event.sessionId} ${_detailOf(event)}');
      }
    });
    if (_chance(30)) engine.host.leases.isRefusing = true;
    if (_chance(30)) engine.host.update(isForeground: false);
    engine.prompts.start();
  }

  static String _detailOf(RuntimeEvent event) => switch (event) {
    TurnCompleted(:final status, :final text, :final failure) =>
      '${status.name} "$text" ${failure ?? ''}',
    ToolStarted(:final callId) => callId,
    ToolCompleted(:final callId, :final result) => '$callId ${result.text}',
    SessionStateChanged(:final pending) =>
      '${[for (final each in pending) each.status.name]}',
    _ => '',
  };

  static bool _rewrites(SessionChange change) => switch (change) {
    RewindSession() || CompactSession() || ResetSession() => true,
    _ => false,
  };

  Future<void> _kill() async {
    _log('KILL');
    if (_isFull) _fill(isFull: false);
    final old = _engine;
    _home = crashImage(_home, 'image$_starts');
    _start();
    await old.close();
  }

  // The model.

  Stream<LlmEvent> _model(LlmRequest request, Map<String, List<String>> last) {
    try {
      return _withState(_reply(request, last));
    } on Object catch (error, stack) {
      _log('FAILED $error $stack');
      _failure ??= error;
      rethrow;
    }
  }

  /// Gives some answers a state that names their pieces, which do not always
  /// come in the order of text and calls.
  Stream<LlmEvent> _withState(Stream<LlmEvent> answer) {
    if (_chance(50)) return answer;
    final isMixed = _chance(50);
    return answer.map((event) {
      if (event is! LlmCompleted) return event;
      final parts = [
        for (final part in event.message.parts)
          if (part case TextPart(:final text) when text.length > 2) ...[
            TextPart(text.substring(0, 2)),
            TextPart(text.substring(2)),
          ] else
            part,
      ];
      if (isMixed && parts.length > 2) parts.insert(1, parts.removeLast());
      return LlmCompleted(
        message: LlmMessage(
          LlmRole.assistant,
          parts,
          replay: ReplayState(
            format: 'wire',
            host: 'host',
            model: 'model',
            items: [
              {'pieces': _namesOf(parts)},
            ],
          ),
        ),
        finish: event.finish,
        usage: event.usage,
        model: event.model,
        reasoning: event.reasoning,
      );
    });
  }

  static List<String> _namesOf(List<ContentPart> parts) => [
    for (final part in parts)
      part is ToolCallPart ? part.id : (part as TextPart).text,
  ];

  Stream<LlmEvent> _reply(LlmRequest request, Map<String, List<String>> last) {
    if (request.purpose == LlmPurpose.title) {
      return FakeLlm.say('{"title": "Some title"}')(request);
    }
    if (request.purpose == LlmPurpose.compaction) {
      return FakeLlm.say('## Goal\nSomething.')(request);
    }
    _check(() {
      expectValid(request.messages);
      for (final message in request.messages) {
        if (message.replay case final state?) {
          expect(_namesOf(message.parts), state.items.single['pieces']);
        }
      }
    });
    final sent = [
      jsonEncode([request.system.stable, request.system.context]),
      for (final message in request.messages)
        '${message.role.name} ${messagesOf(LlmRequest(models: request.models, system: request.system, messages: [message], cancel: request.cancel))}',
    ];
    final session = request.sessionId!;
    if (last[session] case final before?) {
      _check(
        () => expect(
          sent.take(before.length).toList(),
          before,
          reason: 'The history changed in $session',
        ),
      );
    }
    last[session] = sent;

    final id = _promptIn(request);
    ToolCallPart call(String name, [int n = 0]) => ToolCallPart(
      id: '$name-$id-$n-${_count++}',
      name: name,
      argumentsJson: '{"n":$id}',
    );
    final text = _chance(50) ? 'text ' * _random.nextInt(4) : '';
    if (_isCalm) return FakeLlm.say('calm')(request);
    // Nothing is left to say after housekeeping.
    if (sent.last.contains('memory') && _chance(60)) {
      return FakeLlm.say('')(request);
    }
    if (_chance(35) && _asked.add(id)) {
      return FakeLlm.callTools([
        if (_chance(50)) call('read'),
        call('send'),
        if (_chance(50)) call('read', 1),
      ], text: text)(request);
    }
    final kind = _random.nextInt(14);
    // The provider refuses the history, which may change after that.
    if (kind == 13) last.remove(session);
    return switch (kind) {
      0 || 1 => FakeLlm.callTools([call('read'), call('read', 1)], text: text),
      2 => FakeLlm.callTools([call('contacts')], text: text),
      3 => FakeLlm.fail(LlmFailure.network, partial: text),
      4 => FakeLlm.fail(LlmFailure.billing, partial: text),
      5 => FakeLlm.say(''),
      6 => FakeLlm.hang(partial: text),
      7 => FakeLlm.callTools([call('memory')], text: 'Noted.'),
      13 => FakeLlm.fail(LlmFailure.formatError),
      _ => FakeLlm.say('${text}end', chunk: 3),
    }(request);
  }

  /// The number of the prompt the model answers.
  static int _promptIn(LlmRequest request) {
    final pattern = RegExp(r'#(\d+)');
    for (final message in request.messages.reversed) {
      if (message.role != LlmRole.user) continue;
      for (final part in message.parts.whereType<TextPart>()) {
        final match = pattern.allMatches(part.text).lastOrNull;
        if (match != null) return int.parse(match[1]!);
      }
    }
    return -1;
  }

  // People and the system.

  List<SessionRecord> get _sessions => [
    for (final session
        in _engine.sessions.list(const SessionQuery(limit: 100)).sessions)
      if (session.endedAt == null) session,
  ];

  Future<SessionRecord> _create() => _engine.sessions.create(
    NewSession(requestId: 'session-${_count++}', key: 'key-$_count'),
    by: Principal.owner,
  );

  /// From now on nothing can be stored, or anything can again. The phone is
  /// full, or a table cannot be written.
  void _fill({required bool isFull}) {
    _isFull = isFull;
    _log(isFull ? 'full' : 'not full any more');
    final store = _engine.store;
    if (!isFull) {
      store
        ..execute('DROP TRIGGER IF EXISTS full')
        ..execute('PRAGMA max_page_count = 1000000');
      return;
    }
    if (_chance(50)) {
      // SQLite makes it as small as the file is.
      store.execute('PRAGMA max_page_count = 1');
      return;
    }
    final statement = _pick(const [
      'INSERT ON messages',
      'UPDATE ON messages',
      'UPDATE ON sessions',
      'INSERT ON session_admissions',
      'UPDATE ON session_admissions',
      'INSERT ON tool_starts',
      'DELETE ON tool_starts',
      'INSERT ON mutation_receipts',
      'INSERT ON usage_daily',
      'INSERT ON system_prompts',
    ]);
    final how = _pick(const ['ABORT', 'ROLLBACK']);
    _log('  $statement $how');
    store.execute(
      'CREATE TRIGGER full BEFORE $statement '
      "BEGIN SELECT RAISE($how, 'full'); END",
    );
  }

  static bool _isFullError(Object error) =>
      error is Exception && '$error'.contains('full');

  Future<void> _act() async {
    final engine = _engine;
    // The worst moment is the most interesting one.
    if (_chance(_isSending ? 40 : 4)) return _kill();
    if (_chance(_isFull ? 10 : 3)) return _fill(isFull: !_isFull);
    if (_chance(5) || _sessions.isEmpty) {
      try {
        await _create();
      } on Exception catch (error) {
        if (!_isFullError(error)) rethrow;
        if (_sessions.isEmpty) return;
      }
    }
    final session = _pick(_sessions).id;
    final prompts = engine.prompts;
    final open = engine.store.admissions.open(session);
    void attempt(String what, Future<Object?> work, {bool mustWork = false}) {
      _log('$what $session');
      unawaited(
        work.then<void>(
          (_) {},
          onError: (Object error, StackTrace stack) {
            if (mustWork || error is! RuntimeRefusal && !_isFullError(error)) {
              Error.throwWithStackTrace(error, stack);
            }
            _log('  $what failed: $error');
          },
        ),
      );
    }

    if (_views[session] == null || _chance(5)) {
      _views[session] = ClientView(
        engine.sessions.snapshot(session, messageLimit: 1000),
      );
    }
    final undecided = [
      for (final each in open)
        if (each.status == AdmissionStatus.unknown) each,
    ];
    if (undecided.isNotEmpty && _chance(25)) {
      _views.remove(session); // What it had written is stored now.
      return attempt(
        'decide',
        prompts.resolveUnknown(undecided.first.id, retry: _chance(60)),
      );
    }
    // Stop, and the loss of the permission to work, matter most when nothing
    // can be stored.
    final action = _isFull && _chance(30)
        ? _pick(const [7, 17])
        : _random.nextInt(26);
    switch (action) {
      case < 7:
        final id = _count++;
        _by[id] = _pick([_ana, _ana, Principal.owner, Principal.system]);
        attempt(
          'submit #$id',
          _submit(
            id,
            session,
            insteadOf: _chance(20) && open.isNotEmpty ? open.first.id : null,
          ),
        );
      case 7:
        attempt(
          'stop',
          prompts.interrupt(session, holdQueue: _chance(50)),
          mustWork: true,
        );
      case 8:
        attempt('resume', prompts.resumeQueue(session));
      case 9:
        attempt('steer', prompts.steer(session, 'note', by: Principal.owner));
      case 10:
        attempt(
          'redirect',
          prompts.redirect(session, 'other way', by: Principal.owner),
        );
      case 11 when open.isNotEmpty:
        _views.remove(session);
        attempt('cancel', prompts.cancel(_pick(open).id));
      case 12:
        final asked = [
          for (final message
              in engine.sessions
                  .messages(session, const MessageQuery())
                  .messages)
            if (message.role == 'user' && message.displayKind == null) message,
        ];
        if (asked.isEmpty) return;
        final message = _pick(asked);
        attempt(
          'rewind to "${message.text}"',
          _change(session, RewindSession(message.id)),
        );
      case 13:
        attempt('reset', _change(session, const ResetSession()));
      case 14:
        attempt('branch', _change(session, const BranchSession()));
      case 15:
        attempt('compact', _change(session, const CompactSession()));
      case 16:
        attempt('delete', _change(session, const DeleteSession()));
      case 17:
        engine.host.leases.expireAll();
        _log('leases expire');
      case 18:
        engine.host.leases.isRefusing = !engine.host.leases.isRefusing;
        _log('leases refused: ${engine.host.leases.isRefusing}');
      case 19:
        engine.host.update(isForeground: !engine.host.status.isForeground);
        _log('foreground: ${engine.host.status.isForeground}');
      case 22:
        engine.host.update(batteryPercent: _pick(const [80, 15, 4]));
        _log('battery: ${engine.host.status.batteryPercent}');
      case 20 when _admitted.isNotEmpty:
        final first = _pick([..._admitted.entries]);
        final isGone = prompts.find(first.value.admission) == null;
        if (_hasDeleted && isGone) return;
        attempt(
          'repeat #${first.key}',
          _submit(first.key, first.value.session),
        );
      case 21 when _changed.isNotEmpty:
        final first = _pick([..._changed.entries]);
        attempt('repeat ${first.key}', _mutate(first.value.mutation));
      default:
        _answer();
    }
  }

  Future<void> _submit(int id, String sessionId, {String? insteadOf}) async {
    final admitted = _admitted;
    final admission = await _engine.submit(
      sessionId,
      'Do #$id',
      submissionId: 'p$id',
      by: _by[id]!,
      interruptAdmissionId: insteadOf,
    );
    final first = admitted[id] ??= (
      session: sessionId,
      admission: admission.id,
    );
    _check(() => expect(admission.id, first.admission, reason: 'ran again'));
  }

  Future<void> _change(String sessionId, SessionChange change) {
    _hasDeleted |= change is DeleteSession;
    return _mutate(
      SessionMutation(
        sessionId: sessionId,
        requestId: 'change-${_count++}',
        change: change,
      ),
    );
  }

  Future<void> _mutate(SessionMutation mutation) async {
    final changed = _changed;
    final receipt = canonicalJson(
      receiptToJson(
        await _engine.sessions.mutate(mutation, by: Principal.owner),
      ),
    );
    final first = changed[mutation.requestId] ??= (
      mutation: mutation,
      receipt: receipt,
    );
    _check(() => expect(receipt, first.receipt, reason: 'changed again'));
  }

  void _answer() {
    for (final prompt in _engine.interactions.open()) {
      _log('answer');
      _engine.interactions
          .approve(
            prompt.id,
            _chance(70) ? ApprovalChoice.once : ApprovalChoice.deny,
            by: Principal.owner,
          )
          .ignore();
    }
  }

  Future<void> _calmDown() async {
    _log('CALM');
    _isCalm = true;
    if (_isFull) _fill(isFull: false);
    final engine = _engine;
    engine.host.leases.isRefusing = false;
    engine.host.update(isForeground: true, batteryPercent: 80);
    for (final session in engine.store.sessions.withOpenAdmissions()) {
      await engine.prompts.interrupt(session.id, holdQueue: false);
    }
    for (var round = 0; round < 200; round++) {
      _answer();
      final waiting = engine.store.sessions.withOpenAdmissions();
      if (waiting.isEmpty) break;
      for (final session in waiting) {
        for (final open in engine.store.admissions.open(session.id)) {
          if (open.status == AdmissionStatus.unknown) {
            _views.remove(session.id);
            await engine.prompts.resolveUnknown(open.id, retry: _chance(50));
          }
        }
        await engine.prompts.resumeQueue(session.id);
      }
      await engine.settled();
    }
    expect(
      [
        for (final session in engine.store.sessions.withOpenAdmissions())
          for (final open in engine.store.admissions.open(session.id))
            '${session.id} ${open.status.name}',
      ],
      isEmpty,
      reason: 'stuck',
    );
    await engine.settled();
    expect(engine.interactions.open(), isEmpty);
    expect(engine.host.leases.held, isEmpty);
    for (final MapEntry(key: id, value: view) in _views.entries) {
      if (engine.store.sessions.find(id) == null) continue;
      final snapshot = engine.sessions.snapshot(id, messageLimit: 1000);
      expect('$view', '${ClientView(snapshot)}');
    }
    for (final session in _sessions) {
      final shown = engine.sessions
          .messages(session.id, const MessageQuery(limit: 1000))
          .messages
          .where(
            (message) =>
                (message.role == 'user' || message.role == 'assistant') &&
                message.displayKind != 'hidden' &&
                message.displayKind != 'compaction',
          );
      expect(session.messageCount, shown.length, reason: 'a wrong count');
    }
  }
}
