import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/machine.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/ports/outbox.dart';
import 'package:fc_core/fc_core.dart';

import '../../support/chat_app.dart';
import 'crowd.dart';
import 'crowd_facts.dart';
import 'slow_socket.dart';

/// Somebody with the app of their own.
final class Person implements HttpRequester {
  Person(this._crowd, this.name);

  final Crowd _crowd;
  final String name;
  late final ChatApp app = ChatApp(dial: _dial, requester: this);
  SlowSocket? _socket;
  bool isCut = false;

  /// How many rows this one gets at most for one question.
  late int limit = _crowd.chance(0.3) ? 100 : 3 + _crowd.random.nextInt(12);
  late final int _slowness = _crowd.chance(0.3)
      ? 0
      : 1 + _crowd.random.nextInt(25);

  late ChatHandle chat;
  bool hasChat = false;
  StreamSubscription<Timeline>? _watching;

  Duration get _delay => _slowness == 0
      ? Duration.zero
      : Duration(milliseconds: _crowd.random.nextInt(_slowness));

  Future<void> begin() async {
    app.start();
    await app.connected();
  }

  Future<MessageSocket> _dial(CancelToken cancel) async {
    if (isCut || _crowd.isDown) throw const SocketException('Nobody answers');
    return _socket = SlowSocket(
      _crowd.gateway.connectApp(),
      () => _delay,
      _crowd.isLoud ? (m) => _crowd.note('   $name < ${brief(m)}') : null,
    );
  }

  @override
  Future<HttpReply> send(HttpCall call) async {
    if (isCut || _crowd.isDown) throw const SocketException('Nobody answers');
    await Future<void>.delayed(_delay);
    if (isCut || _crowd.isDown) throw const SocketException('Nobody answers');
    final asked = int.tryParse(call.query['limit'] ?? '');
    final small = asked == null || !call.path.endsWith('/messages')
        ? call
        : HttpCall(
            call.method,
            call.path,
            query: {...call.query, 'limit': '${min(asked, limit)}'},
            headers: call.headers,
            body: call.body,
          );
    final reply = await _crowd.gateway.callFromApp(small);
    if (_crowd.isLoud) {
      final json = reply.json;
      final rows = json is Map ? json['messages'] : null;
      final body = rows is List
          ? [for (final row in rows.cast<JsonMap>()) row['id']]
          : '';
      _crowd.note(
        '   $name ${call.method} ${call.path} ${small.query} -> ${reply.status} $body',
      );
    }
    await Future<void>.delayed(_delay);
    if (isCut) throw const SocketException('Nobody answers');
    return reply;
  }

  @override
  void close() {}

  Future<void> drop() async {
    await _socket?.close(1006);
    await Future<void>.delayed(Duration.zero);
    if (!isCut) app.machine.retry();
  }

  Future<void> restart() async {
    _crowd.note('$name starts the app again');
    final from = chat.details.value.ref ?? _crowd.ref;
    await _watching?.cancel();
    chat.close();
    await app.restart();
    look(app.openChat(from));
  }

  void look(ChatHandle next) {
    unawaited(_watching?.cancel());
    chat = next;
    hasChat = true;
    _seen.clear();
    _shown = const [];
    _ids.clear();
    _check(next.timeline.value);
    _watching = next.timeline.changes.listen(_check);
    if (_crowd.isLoud) _noteOutbox();
    if (_crowd.chance(0.5)) next.isVisible = true;
  }

  void _noteOutbox() {
    final ref = chat.details.value.ref;
    if (ref == null) return;
    unawaited(_sending?.cancel());
    _sending = app.outbox
        .of(ref)
        .changes
        .listen(
          (all) => _crowd.note(
            '   $name has ${[for (final own in all) '${own.message.text}: ${own.state}']}',
          ),
        );
  }

  StreamSubscription<List<Outgoing>>? _sending;

  void say(SendMode mode) {
    final text = _crowd.word('user');
    chat.send(ChatMessage(text: '$text please'), mode: mode);
    _crowd.said.add(text);
    _crowd.note('$name says $text ${mode.name}');
  }

  Iterable<UserMessage> get messages =>
      chat.timeline.value.items.whereType<UserMessage>();

  bool get isConnected => app.machine.link.value is LinkUp;

  bool get isQuiet =>
      isConnected &&
      _socket?.onTheirWay == 0 &&
      chat.timeline.value.state == TimelineState.current &&
      !chat.details.value.isRunning &&
      chat.timeline.value.items.every(
        (item) => switch (item) {
          UserMessage(:final send) => send is Sent,
          Work(:final isRunning) => !isRunning,
          AgentReply(:final live) => live == null,
          _ => true,
        },
      );

  // What is on the screen.

  /// The id of what has a word, by its kind and the word.
  final Map<String, String> _ids = {};

  /// The text in which a word was seen last, and how often something had been
  /// taken away until then.
  final Map<String, (String, int)> _seen = {};
  List<String> _shown = const [];

  static List<(String, String, String)> _wordsOf(Timeline timeline) => [
    for (final item in timeline.items)
      ...switch (item) {
        UserMessage(:final id, :final text) => [('user', text, id)],
        AgentReply(:final id, :final text, :final live) => [
          ('reply', live?.text ?? text, id),
        ],
        Work(:final entries) => [
          for (final entry in entries)
            switch (entry) {
              ToolStep(:final id, :final arguments) => (
                'tool',
                '${arguments['path']}',
                id,
              ),
              Thought(:final id, :final text, :final live) => (
                'thought',
                live?.text ?? text,
                id,
              ),
              Interim(:final id, :final text) => ('interim', text, id),
              Helper(:final id, :final goal) => ('helper', goal, id),
            },
        ],
        _ => const <(String, String, String)>[],
      },
  ];

  ChatFacts get facts => (
    order: [
      for (final (_, text, _) in _wordsOf(chat.timeline.value)) ?wordIn(text),
    ],
    results: {
      for (final item in chat.timeline.value.items)
        if (item is Work)
          for (final step in item.entries.whereType<ToolStep>())
            '${step.arguments['path']}': ?wordIn(step.output ?? ''),
    },
    answers: {
      for (final item in chat.timeline.value.items)
        if (item is AgentReply) ?wordIn(item.text),
    },
  );

  List<String> get lines => _linesOf(chat.timeline.value);

  static List<String> _linesOf(Timeline timeline) => [
    for (final item in timeline.items)
      ...switch (item) {
        UserMessage(:final text, :final send, :final wasSteering) => [
          'me${wasSteering ? ' (note)' : ''}: $text ${send.runtimeType}',
        ],
        AgentReply(:final text, :final live, :final end) => [
          'agent: ${short(live?.text ?? text)} ${end.name}',
        ],
        Work(:final entries, :final isRunning) => [
          'work${isRunning ? ' runs' : ''}',
          for (final entry in entries)
            switch (entry) {
              ToolStep(
                :final tool,
                :final state,
                :final arguments,
                :final output,
              ) =>
                '  $tool ${arguments['path']} ${state.name} $output',
              Thought(:final text) => '  thought $text',
              Interim(:final text) => '  "${short(text)}"',
              Helper(:final goal) => '  helper $goal',
            },
        ],
        ChatFailure(
          :final kind,
          :final detail,
          :final provider,
          :final canContinue,
        ) =>
          ['failure ${kind.name} $detail $provider $canContinue'],
        _ => const <String>[],
      },
  ];

  String get picture => _pictureOf(chat.timeline.value);

  String _pictureOf(Timeline timeline) => [
    timeline.state.name,
    'limit $limit slowness $_slowness',
    ..._linesOf(timeline),
    for (final item in timeline.items) '    ${item.id}',
  ].join('\n');

  /// What was on the screen before.
  Timeline? _last;

  void _check(Timeline timeline) {
    final last = _last;
    _last = timeline;
    void wrong(String what) => _crowd.report(
      [
        '$name: $what',
        _pictureOf(timeline),
        if (last != null) 'BEFORE\n${_pictureOf(last)}',
      ].join('\n'),
    );
    final ids = <String>{};
    for (final item in timeline.items) {
      if (!ids.add(item.id)) wrong('the id ${item.id} is there twice');
      if (item is! Work) continue;
      for (final entry in item.entries) {
        if (!ids.add(entry.id)) wrong('the id ${entry.id} is there twice');
      }
    }
    // What was said last has its place only when something answers it: others
    // may have been first.
    final waiting = {
      for (final item in timeline.items.reversed.takeWhile(
        (item) => item is UserMessage,
      ))
        item.id,
      for (final item in timeline.items)
        if (item is UserMessage && item.send is! Sent) item.id,
    };
    final now = <String>{};
    final shown = <String>[];
    for (final (kind, text, id) in _wordsOf(timeline)) {
      final word = wordIn(text);
      if (word == null) continue;
      // Whoever regenerates says the same again, before the old words are gone.
      final isAgain = kind == 'user' && _crowd.rewrites > 0;
      if (!now.add(word) && !isAgain) wrong('$word is there twice');
      final key = '$kind $word';
      if (_ids[key] case final known? when known != id && !isAgain) {
        wrong('$key was $known and is $id');
      }
      _ids[key] = id;
      if (!waiting.contains(id)) shown.add(word);
      if (_seen[word] case (final before, final losses) when kind != 'user') {
        final goesOn = text.startsWith(before.trimRight());
        final wasCut =
            before.startsWith(text.trimRight()) && losses != _crowd.losses;
        if (!goesOn && !wasCut) {
          wrong('$word said "${short(before)}" and now "${short(text)}"');
        }
      }
      _seen[word] = (text, _crowd.losses);
    }
    final stored = _crowd.isDown || !_crowd.hasRef
        ? null
        : _crowd.stored().order.toSet();
    for (final word in _shown) {
      if (now.contains(word)) continue;
      final (_, losses) = _seen[word]!;
      if (stored != null && stored.contains(word)) {
        // Somebody can say the same again when it is gone.
        if (word.startsWith('user') && _crowd.rewrites > 0) continue;
        wrong('$word went away and is stored');
      } else if (losses == _crowd.losses &&
          // The phone stores no thought of a turn that said nothing else.
          !word.startsWith('thought') &&
          _crowd.rewrites + _crowd.crashes == 0 &&
          !_crowd.isBusy) {
        wrong('$word went away');
      }
    }
    final both = _shown.toSet().intersection(shown.toSet());
    final then = _shown.where(both.contains).join(' ');
    final next = shown.where(both.contains).join(' ');
    if (then != next && _crowd.rewrites == 0) {
      wrong('the order was $then and is $next');
    }
    _shown = shown;
  }
}
