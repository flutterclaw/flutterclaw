/// Everything around the phone while a journey uses the real app: a model that
/// knows what it is going to say, and people at computers that connect to the
/// agents of the phone.
///
///     dart run test/devices/companion.dart
///
/// The journey asks for something with `ask /…`, and the answer is one line.
/// Android reaches this computer as 10.0.2.2.
library;

import 'dart:async';
import 'dart:io';

import '../boot/model_server.dart';
import 'guests.dart';

const _modelPort = 8811;
const _port = 8812;
final _space = RegExp(r'[\s,]+');

Future<void> main() async {
  final model = await ModelServer.start(port: _modelPort)
    // Beside the journal of the journey it tells who let the other one wait.
    ..log = (line) => stdout.writeln('${DateTime.now().toUtc()} $line');
  final companion = Companion(
    model,
    hermes: HermesGuest(port: 9120),
    openClaw: OpenClawGuest(port: 18789),
  );
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, _port);
  stdout.writeln('The companion listens at port $_port');
  await for (final request in server) {
    unawaited(companion.answer(request));
  }
}

final class Companion {
  Companion(this.model, {required this.hermes, required this.openClaw}) {
    _teach();
  }

  final ModelServer model;
  final HermesGuest hermes;
  final OpenClawGuest openClaw;

  /// The second half of an answer waits for this.
  Completer<void> _half = Completer();

  void _teach() {
    model.titles.addAll({
      'the clock app': 'The alarms',
      'capital of France': 'The capital of France',
      'Which Linux': 'The Linux on this phone',
      'Remind me in': 'A reminder for the cat',
    });
    model.turns.addAll({
      'you speak first': (reply) =>
          reply.say('Hello, I am Molty. What may I call you?'),
      'capital of France': (reply) async {
        await reply.say('It is **Par');
        await _half.future;
        await reply.say('is**, on the Seine.');
      },
      // Long enough to be stopped, or for the app to be ended in the middle.
      'Count slowly': (reply) async {
        for (var i = 1; i <= 600; i++) {
          await reply.say('number $i, ');
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      },
      'Show me the train': (reply) => reply.call('open', {
        'action': 'url',
        'target': 'https://example.com/tickets',
      }),
      'example.com/tickets': (reply) => reply.say('There are the tickets.'),
      'did not allow': (reply) => reply.say('Then I leave it.'),
      'Open the clock app': (reply) => reply.call('screen', {
        'action': 'open_app',
        'apps': ['Clock'],
        'task': 'Read the alarms',
      }),
      'In Clock:': (reply) => reply.say('The clock is open.'),
      'Remind me in': (reply) => reply.call('cronjob_manage', {
        'action': 'create',
        'name': 'Cat',
        'schedule': 'in 2m',
        'prompt': 'Say that the cat is hungry',
      }),
      'Created': (reply) => reply.say('I will remind you.'),
      'Which Linux': (reply) =>
          reply.call('terminal', {'command': 'echo hello from \$(uname -m)'}),
      'hello from': (reply) => reply.say('Linux says hello.'),
      'from the computer': (reply) => reply.say('Hello, computer.'),
      'from the other phone': (reply) => reply.say('Hello, other phone.'),
      'the cat is hungry': (reply) => reply.say('The cat is hungry.'),
      'water the plants': (reply) => reply.say('The plants need water.'),
      'Which roses': (reply) => reply.say('Old garden roses.'),
    });
  }

  Future<void> answer(HttpRequest request) async {
    final response = request.response;
    try {
      response.write(await take(request.uri.pathSegments.join('/')));
    } on Object catch (problem) {
      response
        ..statusCode = HttpStatus.internalServerError
        ..write(problem);
    }
    await response.close();
  }

  /// Does what a step asks for, such as `hermes/say`.
  Future<String> take(String what) async {
    switch (what) {
      case 'go-on':
        _half.complete();
        _half = Completer();
        return 'ok';
      case 'questions':
        return '${model.asked.length}';
      case 'refused':
        return '${model.refused}';
      case 'hermes/status':
        return hermes.status();
      case 'hermes/sign-in':
        return hermes.signIn();
      case 'hermes/say':
        return hermes.say('Hello from the computer');
      case 'openclaw/say':
        return openClaw.say('Hello from the other phone');
      case 'face/on':
        await _simulator([
          '-s',
          'com.apple.BiometricKit.enrollmentChanged',
          '1',
        ]);
        return _simulator(['-p', 'com.apple.BiometricKit.enrollmentChanged']);
      case 'face/match':
        // The question has to be on the screen.
        await Future<void>.delayed(const Duration(seconds: 3));
        return _simulator(['-p', 'com.apple.BiometricKit_Sim.pearl.match']);
    }
    if (what.startsWith('openclaw/connect/')) {
      // Whatever a screen reader says around it, the code is the longest word.
      final words = what.substring('openclaw/connect/'.length).split(_space);
      words.sort((a, b) => a.length - b.length);
      return openClaw.connect(words.last);
    }
    throw StateError('Nobody knows how to do $what');
  }

  /// Plays the face in front of the iPhone.
  Future<String> _simulator(List<String> message) async {
    final result = await Process.run('xcrun', [
      ...['simctl', 'spawn', 'booted', 'notifyutil'],
      ...message,
    ]);
    if (result.exitCode != 0) throw StateError('${result.stderr}');
    return 'ok';
  }
}
