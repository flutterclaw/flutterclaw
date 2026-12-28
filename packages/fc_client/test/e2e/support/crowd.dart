import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fc_client/src/api/chat.dart';
import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_gateway/fc_gateway.dart';
import 'package:fc_llm/fc_llm.dart';
import 'package:fc_runtime/fc_runtime.dart'
    show MessageQuery, MessageRecord, ToolResult;
import 'package:fc_runtime/testing.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'crowd_facts.dart';
import 'crowd_person.dart';

final class Crowd {
  Crowd(this.random, {required this.isLoud});

  final Random random;
  final bool isLoud;
  final List<String> story = [];
  final Stopwatch _watch = Stopwatch()..start();
  late TestRuntime phone;
  late ClawGateway gateway;
  ChatRef? _ref;
  ChatRef get ref => _ref!;
  final List<Person> people = [];
  final List<Future<void>> _doing = [];

  /// Counts what can take something away that was on a screen.
  int losses = 0;
  int crashes = 0;

  /// Counts what says something again under another name, or in another order.
  int rewrites = 0;
  bool isDown = false;
  int _words = 0;
  int _calls = 0;
  String? problem;

  /// What was said and has to be there in the end.
  final Set<String> said = {};

  String word(String kind) => '$kind${_words++}z';
  bool chance(double share) => random.nextDouble() < share;
  void note(String line) {
    story.add('${_watch.elapsedMilliseconds} $line');
  }

  Future<void> run() async {
    if (isLoud) {
      final log = Logger.root.onRecord.listen(
        (record) => note('   log ${record.loggerName}: ${record.message}'),
      );
      addTearDown(log.cancel);
    }
    phone = await TestRuntime.open(tearDown: addTearDown);
    addTearDown(() => gateway.close());
    _serve();
    for (final name in ['A', 'B', 'C']) {
      final person = Person(this, name);
      people.add(person);
      await person.begin();
    }
    try {
      _fillScript();
      final first = people.first;
      final chat = first.app.newChat();
      first.look(chat);
      first.say(SendMode.now);
      await wait(() => chat.details.value.ref != null, 'the chat has its id');
      _ref = chat.details.value.ref!;
      for (final person in people.skip(1)) {
        person.look(person.app.openChat(ref));
      }
      final steps = 8 + random.nextInt(25);
      for (var i = 0; i < steps && problem == null; i++) {
        _fillScript();
        await _act(people[random.nextInt(people.length)]);
        await Future<void>.delayed(
          Duration(milliseconds: chance(0.4) ? 0 : random.nextInt(40)),
        );
      }
      if (problem case final problem?) fail(problem);
      await _settle();
      if (problem case final problem?) fail(problem);
      await _compare();
    } on Object {
      printOnFailure(story.join('\n'));
      for (final person in people.where((person) => person.hasChat)) {
        printOnFailure('${person.name}\n${person.picture}');
      }
      if (hasRef && !isDown) printOnFailure('STORED\n${tableOf(_rows())}');
      rethrow;
    }
  }

  void _serve() {
    phone.runtime.tools
      ..register(FakeTool('look', handler: _use))
      ..register(FakeTool('peek', isParallelSafe: true, handler: _use));
    gateway = ClawGateway(
      runtime: phone.runtime,
      clients: ClientStore(GatewayDb.memory()),
    );
  }

  Future<ToolResult> _use(Object _, Object _) async {
    await Future<void>.delayed(Duration(milliseconds: random.nextInt(20)));
    final said = '${word('result')} of it';
    return chance(0.2)
        ? ToolResult.error('Error: $said')
        : ToolResult(text: said);
  }

  /// Wide letters take many tokens, so a few of these make a summary worth it.
  String get _padding => chance(0.25) ? ' ${'漢' * 9000}' : '';

  void _fillScript() {
    final model = phone.model;
    while (model.remaining < 25) {
      final thought = chance(0.4) ? '${word('thought')} about it' : '';
      final text = '${word('text')} so it is$_padding';
      final chunk = 3 + random.nextInt(20);
      final pause = random.nextInt(6);
      if (chance(0.05)) {
        model.fails(LlmFailure.contextOverflow);
      } else if (chance(0.05)) {
        model.fails(LlmFailure.formatError, first: chance(0.5) ? text : '');
      } else if (chance(0.45)) {
        final hasText = chance(0.6);
        final name = chance(0.5) ? 'peek' : 'look';
        final calls = [
          for (var i = random.nextInt(3); i >= 0; i--)
            ToolCallPart(
              id: 'call_${++_calls}',
              name: name,
              argumentsJson: jsonEncode({'path': word('place')}),
            ),
        ];
        model.answers(
          (request) => _reply(
            request,
            thought,
            hasText ? text : '',
            calls,
            chunk,
            pause,
          ),
        );
      } else {
        model.answers(
          (request) => _reply(request, thought, text, const [], chunk, pause),
        );
      }
    }
  }

  static Stream<LlmEvent> _reply(
    LlmRequest request,
    String thought,
    String text,
    List<ToolCallPart> calls,
    int chunk,
    int pause,
  ) async* {
    yield LlmStarted(request.models.first);
    if (thought.isNotEmpty) yield ReasoningDelta(thought);
    for (
      var at = 0;
      at < text.length;
      at = at < 40 ? at + chunk : text.length
    ) {
      try {
        await request.cancel.delay(Duration(milliseconds: pause));
      } on CancelledException {
        throw LlmException(
          LlmFailure.cancelled,
          'Cancelled',
          partialText: text.substring(0, at),
        );
      }
      final end = at < 40 ? min(at + chunk, text.length) : text.length;
      yield TextDelta(text.substring(at, end));
    }
    for (final (index, call) in calls.indexed) {
      yield ToolCallStarted(index, call.name);
    }
    yield LlmCompleted(
      message: LlmMessage(LlmRole.assistant, [
        if (text.isNotEmpty) TextPart(text),
        ...calls,
      ]),
      finish: calls.isEmpty ? LlmFinish.stop : LlmFinish.toolCalls,
      usage: const LlmUsage(input: 10, output: 5, calls: 1),
      model: request.models.first,
      reasoning: thought,
    );
  }

  Future<void> _act(Person who) async {
    switch (random.nextInt(34)) {
      case < 10:
        who.say(chance(0.65) ? SendMode.now : SendMode.afterThis);
      case 10 || 11:
        _start(who, 'stops', who.chat.stop);
      case 12:
        _start(who, 'goes on', who.chat.goOn);
      case < 17:
        note('${who.name} loses the connection');
        await who.drop();
      case 17 || 18:
        note('${who.name} is ${who.isCut ? 'back' : 'cut off'}');
        who.isCut = !who.isCut;
        await who.drop();
      case 19 when chance(0.6):
        note('the phone crashes');
        crashes++;
        losses++;
        isDown = true;
        await gateway.close();
        await phone.crash();
        _serve();
        isDown = false;
        losses++;
        for (final person in people) {
          await person.drop();
        }
      case 20:
        await who.restart();
      case 21:
        note('${who.name} opens the chat again');
        who.look(who.app.openChat(ref));
      case 22 || 23:
        _start(who, 'reads older', who.chat.loadOlder);
      case 24:
        final last = who.messages.lastOrNull;
        if (last == null || last.send is! Sent) return;
        losses++;
        rewrites++;
        said.clear();
        _start(who, 'regenerates', who.chat.regenerate);
      case 25:
        final all = who.messages.where((item) => item.canEdit).toList();
        if (all.isEmpty) return;
        final item = all[max(0, all.length - 1 - random.nextInt(3))];
        losses++;
        rewrites++;
        said.clear();
        final text = '${word('user')} said differently';
        _start(
          who,
          'edits ${wordIn(item.text)} to $text',
          () => who.chat.edit(item.id, ChatMessage(text: text)),
        );
      case 26 || 27 || 28:
        _start(who, 'compacts', who.chat.compact);
      case 29:
        final waiting = who.messages.where((item) => item.send is Queued);
        if (waiting.isEmpty) return;
        final item = waiting.first;
        losses++;
        said.remove(wordIn(item.text));
        _start(
          who,
          'takes back ${wordIn(item.text)}',
          () => who.chat.takeBack(item.id),
        );
      case 30:
        final waiting = who.messages.where((item) => item.send is Queued);
        if (waiting.isEmpty) return;
        losses++;
        rewrites++;
        final item = waiting.last;
        _start(
          who,
          'sends ${wordIn(item.text)} now',
          () => who.chat.sendNow(item.id),
        );
      case 31 when chance(0.5):
        await _branch(who);
      default:
        await Future<void>.delayed(Duration(milliseconds: random.nextInt(80)));
    }
  }

  void _start(Person who, String what, Future<void> Function() action) {
    note('${who.name} $what');
    Future<void> run() async {
      _inWork++;
      try {
        await action();
        note('${who.name} $what: done');
      } on Trouble catch (trouble) {
        note('${who.name} $what: ${trouble.kind.name} ${trouble.detail}');
      } on CancelledException {
        note('${who.name} $what: cancelled');
      }
      _inWork--;
      losses++;
    }

    _doing.add(run());
  }

  /// All go on in a copy of the chat.
  Future<void> _branch(Person who) async {
    final items = [
      for (final item in who.chat.timeline.value.items)
        if (item is AgentReply && item.live == null ||
            item is UserMessage && item.send is Sent)
          item,
    ];
    if (items.isEmpty) return;
    final item = items[random.nextInt(items.length)];
    final ChatRef copy;
    try {
      copy = await who.chat.branch(item.id);
    } on Trouble catch (trouble) {
      return note('${who.name} branches: ${trouble.kind.name}');
    }
    note('${who.name} branched at ${item.id}, and all go on there');
    _ref = copy;
    said.clear();
    for (final person in people) {
      person.look(person.app.openChat(copy));
    }
  }

  void report(String what) {
    if (problem != null) return;
    problem = what;
    note('!!! $what');
  }

  /// Counts how often it looked and not the seconds, because a computer with
  /// much to do can stand still for some of them.
  Future<void> wait(bool Function() condition, String what) async {
    for (var looks = 0; !condition(); looks++) {
      if (problem case final problem?) fail(problem);
      if (looks > 5000) fail('It never happened: $what');
      await Future<void>.delayed(const Duration(milliseconds: 3));
    }
  }

  Future<void> _settle() async {
    note('settle');
    for (final person in people) {
      if (!person.isCut) continue;
      person.isCut = false;
      await person.drop();
    }
    await wait(() => _inWork == 0, 'all that was begun is over');
    await Future.wait(_doing);
    var goesOn = 0;
    await wait(() {
      for (final person in people) {
        if (!person.isConnected) person.app.machine.retry();
        for (final item in person.messages) {
          if (item.send is NotSent || item.send is Uncertain) {
            note('${person.name} sends ${item.text} again (${item.send})');
            losses++;
            rewrites++;
            person.chat.resend(item.id);
          }
        }
      }
      final isHeld = people.first.messages.any(
        (item) => item.send is Queued && (item.send as Queued).isHeld,
      );
      if (isHeld && goesOn-- <= 0) {
        goesOn = 50;
        _start(people.first, 'goes on', people.first.chat.goOn);
      }
      return people.every((person) => person.isQuiet);
    }, 'everything is quiet');
    // What was stored last is read a moment after the end.
    for (var i = 0; i < 30; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      if (!people.every((person) => person.isQuiet)) i = 0;
    }
  }

  // What is true.

  bool get hasRef => _ref != null;

  /// Somebody's change is on its way.
  bool get isBusy => _inWork > 0;
  int _inWork = 0;

  List<MessageRecord> _rows() => phone.runtime.sessions
      .messages(ref.chatId, const MessageQuery(limit: 100000))
      .messages;

  ChatFacts stored() => factsOf(_rows());

  Future<void> _compare() async {
    final truth = stored();
    for (final word in said) {
      expect(truth.order, contains(word), reason: 'said and not stored');
    }
    final other = Person(this, 'new')..limit = 100;
    people.add(other);
    await other.begin();
    other.look(other.app.openChat(ref));
    for (final person in people) {
      await wait(() => person.isQuiet, '${person.name} has loaded');
      for (var i = 0; person.chat.timeline.value.hasOlder; i++) {
        // Each page has a row at least.
        if (i > _rows().length) fail('${person.name} gets nothing older');
        await person.chat.loadOlder();
        await Future<void>.delayed(Duration.zero);
        if (problem case final problem?) fail(problem);
      }
      expect(
        person.facts.order,
        truth.order,
        reason: '${person.name} shows what is stored, in its order',
      );
      expect(person.facts.results, truth.results, reason: person.name);
      expect(
        person.facts.answers,
        containsAll(truth.answers),
        reason: '${person.name} sees the end of each turn as its answer',
      );
    }
    for (final person in people) {
      expect(person.lines, other.lines, reason: '${person.name} and a new one');
    }
  }
}
