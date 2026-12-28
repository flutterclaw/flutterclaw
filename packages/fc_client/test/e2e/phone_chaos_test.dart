/// Chats in which everything goes wrong, against the gateway and the runtime of
/// the phone. What is on the screen in the end is what the phone has stored,
/// and nothing that was said is ever missing or there twice.
library;

import 'dart:async';
import 'dart:math';

import 'package:fc_client/src/api/chat_handle.dart';
import 'package:fc_client/src/api/timeline.dart';
import 'package:fc_client/src/api/trouble.dart';
import 'package:fc_runtime/fc_runtime.dart' show ToolResult;
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import '../hermes/support/rig.dart' show until;
import 'support/phone_rig.dart';

const int _firstSeed = int.fromEnvironment('SEED');
const int _count = int.fromEnvironment('COUNT', defaultValue: 12);

void main() {
  for (var seed = _firstSeed; seed < _firstSeed + _count; seed++) {
    test('seed $seed', () => _Chaos(Random(seed)).run());
  }
}

final class _Chaos {
  _Chaos(this._random);

  final Random _random;
  final List<String> _story = [];
  late PhoneRig _rig;
  late ChatHandle _chat;
  late Viewer _viewer;
  StreamSubscription<Timeline>? _watching;

  /// What the user said and did not take back, by id.
  final Map<String, String> _said = {};

  /// It is not known whether these were taken back.
  final Set<String> _doubtful = {};
  int _words = 0;

  String _word(String kind) => '$kind${_words++}z';

  bool _chance(double share) => _random.nextDouble() < share;

  Future<void> run() async {
    _rig = await PhoneRig.open();
    _useServer();
    _look(_rig.newChat());
    try {
      final steps = 6 + _random.nextInt(14);
      for (var i = 0; i < steps; i++) {
        await _act();
        await Future<void>.delayed(
          Duration(milliseconds: _chance(0.5) ? 0 : _random.nextInt(25)),
        );
        if (_problem case final problem?) fail(problem);
      }
      await _settle();
      if (_problem case final problem?) fail(problem);
      await _compare();
    } on Object {
      printOnFailure(_story.join('\n'));
      printOnFailure('SCREEN\n${_viewer.said.join('\n')}');
      rethrow;
    }
  }

  void _useServer() {
    _rig.phone.runtime.tools.register(
      FakeTool(
        'look',
        handler: (_, _) async {
          await Future<void>.delayed(
            Duration(milliseconds: _random.nextInt(8)),
          );
          return ToolResult(text: _word('result'));
        },
      ),
    );
  }

  /// Writes down what the model does next.
  void _fillScript() {
    final model = _rig.model;
    while (model.remaining < 20) {
      final said = [for (var i = _random.nextInt(5); i >= 0; i--) _word('word')]
          .join(' ');
      if (_chance(0.35)) {
        model.callsAll([
          for (var i = _random.nextInt(2); i >= 0; i--)
            ('look', {'at': _word('place')}),
        ], first: _chance(0.6) ? said : '');
      } else {
        model.says(
          said,
          chunk: 4 + _random.nextInt(8),
          pause: Duration(milliseconds: _random.nextInt(5)),
        );
      }
    }
  }

  void _look(ChatHandle chat) {
    _chat = chat;
    _viewer = Viewer(chat);
    _watching = chat.timeline.changes.listen(_check);
  }

  void _note(String line) => _story.add(line);

  Future<void> _act() async {
    _fillScript();
    switch (_random.nextInt(20)) {
      case < 8:
        final text = _word('user');
        final mode = _chance(0.6) ? SendMode.now : SendMode.afterThis;
        final id = _chat.send(ChatMessage(text: text), mode: mode);
        _said[id] = text;
        _note('say $text ${mode.name} $id');
      case 8 || 9:
        _note('stop');
        await _trying(_chat.stop);
      case 10 || 11 || 12:
        _note('drop');
        await _rig.drop();
      case 13:
        _note('cut');
        _rig.isCut = true;
        await _rig.drop();
        await Future<void>.delayed(Duration(milliseconds: _random.nextInt(20)));
      case 14:
        _note('back');
        _rig.isCut = false;
        _rig.machine.retry();
      case 15:
        _note('crash');
        await _rig.crashServer();
        _useServer();
      case 16:
        _note('app starts again');
        final ref = _chat.details.value.ref ?? _rig.lastRef;
        await _watching?.cancel();
        _chat.close();
        await _rig.restartApp();
        _look(_rig.openChat(ref));
      case 17:
        final ref = _chat.details.value.ref;
        if (ref == null) return;
        _note('open again');
        await _watching?.cancel();
        _chat.close();
        _look(_rig.openChat(ref));
      case 18:
        final waiting = [
          for (final item in _viewer.items)
            if (item is UserMessage && item.send is! Sent) item,
        ];
        if (waiting.isEmpty) return;
        final item = waiting[_random.nextInt(waiting.length)];
        _note('take back ${item.text}');
        _doubtful.add(item.id);
        await _trying(() async {
          if (await _chat.takeBack(item.id) != null) _said.remove(item.id);
          _doubtful.remove(item.id);
        });
      default:
        _note('go on');
        await _trying(_chat.goOn);
    }
  }

  Future<void> _trying(Future<void> Function() action) async {
    try {
      await action();
    } on Trouble catch (trouble) {
      _note('  $trouble');
    }
  }

  /// Everything that was said is there once, whatever happens.
  void _check(Timeline timeline) {
    if (_problem != null) return;
    final words = RegExp(r'\b[a-z]+\d+z\b');
    final seen = <String>{};
    for (final line in _viewer.said) {
      for (final match in words.allMatches(line)) {
        if (!seen.add(match[0]!)) return _report('${match[0]} is there twice');
      }
    }
    if (timeline.state != TimelineState.current) return;
    for (final MapEntry(key: id, value: text) in _said.entries) {
      if (_doubtful.contains(id) || seen.contains(text)) continue;
      return _report('$text is missing');
    }
  }

  /// What was wrong on the screen for the first time.
  String? _problem;

  void _report(String problem) {
    _problem = problem;
    final ids = [for (final item in _viewer.items) item.id].join('\n    ');
    _note('!!! $problem\n    ${_viewer.said.join('\n    ')}\n    $ids');
  }

  Future<void> _settle() async {
    _note('settle');
    _rig.isCut = false;
    _rig.machine.retry();
    await _rig.connected();
    bool isQuiet() =>
        _chat.timeline.value.state == TimelineState.current &&
        !_chat.details.value.isRunning &&
        _viewer.items.every(
          (item) => switch (item) {
            UserMessage(:final send) => send is Sent,
            Work(:final isRunning) => !isRunning,
            AgentReply(:final live) => live == null,
            _ => true,
          },
        );
    for (var i = 0; i < 40 && !isQuiet(); i++) {
      if (_viewer.said.any((line) => line.endsWith('(held)'))) {
        _note('go on');
        await _trying(_chat.goOn);
      }
      for (final item in [..._viewer.items]) {
        if (item is UserMessage && item.send is NotSent) {
          _note('resend ${item.text}');
          _chat.resend(item.id);
        }
      }
      await Future<void>.delayed(const Duration(milliseconds: 40));
    }
    // The machine can be between two messages, and what it stored last is read a
    // moment after the end.
    do {
      await until(isQuiet);
      await Future<void>.delayed(const Duration(milliseconds: 50));
    } while (!isQuiet());
  }

  /// The screen shows what somebody sees who opens the chat for the first time.
  Future<void> _compare() async {
    final ref = _chat.details.value.ref;
    if (ref == null) return expect(_said, isEmpty);
    final other = Viewer(await _rig.openElsewhere(ref));
    await until(() => other.chat.timeline.value.state == TimelineState.current);
    while (other.chat.timeline.value.hasOlder) {
      await other.chat.loadOlder();
    }
    while (_chat.timeline.value.hasOlder) {
      await _chat.loadOlder();
    }
    expect(_viewer.said.map(_stored), other.said.map(_stored));
  }

  /// The rows of the gateway do not say which tools failed.
  static String _stored(String line) =>
      line.startsWith('work: ') ? line.replaceAll(' failed', ' done') : line;
}
