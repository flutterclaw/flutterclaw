import 'dart:async';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

void main() {
  group('commands', () {
    test('answer without the model', () async {
      final bench = await Bench.open();
      await bench.channel.receive('/help');
      await bench.sent(1);
      expect(bench.texts.single, contains('/new'));
      expect(bench.phone.model.requests, isEmpty);
    });

    test('tell the owner apart from everybody else', () async {
      final bench = await Bench.open();
      await bench.channel.receive('/whoami', from: 'me');
      await bench.sent(1);
      expect(bench.texts.last, startsWith('You are the owner.'));
      await bench.channel.receive('/memory', from: 'me');
      await bench.sent(2);
      expect(bench.texts.last, '/memory works only in the FlutterClaw app.');
      await bench.channel.receive('/whoami');
      await bench.sent(3);
      expect(bench.texts.last, startsWith('You are not the owner.'));
      await bench.channel.receive('/memory');
      await bench.sent(4);
      expect(bench.texts.last, startsWith('Only the owner of this phone'));
    });

    test('/export sends the owner the chat as a file', () async {
      final bench = await Bench.open();
      await bench.channel.receive('one', from: 'me');
      await bench.sent(1);
      await bench.channel.receive('/export', from: 'me');
      await bench.sent(2);
      final file = bench.channel.sent.last.media.single;
      expect(file.name, endsWith('.md'));
    });

    test('run once, also when repeated after a crash', () async {
      final bench = await Bench.open();
      await bench.channel.receive('one');
      await bench.sent(1);
      await bench.channel.receive('two');
      await bench.sent(2);
      await bench.channel.receive('/undo', id: 'u');
      await bench.sent(3);
      await bench.crash();
      await bench.channel.receive('/undo', id: 'u');
      await pumpEventQueue();
      final session = bench.phone.runtime.sessions.findByKey(
        'agent:default:telegram:direct:ana',
      )!;
      expect(bench.phone.transcript(session.id), [
        'user: one',
        'assistant: ok',
      ]);
    });

    test('keep their place behind what was written before', () async {
      final bench = await Bench.open();
      await Future.wait([
        bench.channel.receive('before'),
        bench.channel.receive('/new'),
        bench.channel.receive('after'),
      ]);
      final requests = bench.phone.model.requests;
      await bench.until(
        () =>
            requests.lastOrNull?.messages.last.text.endsWith('after') ?? false,
      );
      expect(requests.last.messages, hasLength(1));
    });

    test('that do not exist are ordinary messages', () async {
      final bench = await Bench.open();
      await bench.channel.receive('/etc/hosts is broken');
      await bench.channel.receive('/shrug');
      await bench.until(() => bench.phone.model.requests.length == 2);
    });

    test('/stop ends the turn', () async {
      final bench = await Bench.open();
      bench.phone.model.hangs();
      await bench.channel.receive('Count');
      await bench.phone.next<TurnStarted>();
      await bench.channel.receive('/stop');
      final end = await bench.phone.next<TurnCompleted>();
      expect(end.status, TurnStatus.interrupted);
      await bench.sent(1);
      expect(bench.texts, ['Stopped.']);
    });

    test(
      'a stop button ends the turn and goes on with the next message',
      () async {
        final bench = await Bench.open();
        bench.phone.model
          ..hangs()
          ..says('Second.');
        await bench.channel.receive('First');
        await bench.phone.next<TurnStarted>();
        await bench.channel.receive('Then this');
        await bench.channel.deliver(
          StopRequested(
            id: 's',
            chat: FakeChannel.chat(),
            sender: const SenderRef(id: 'ana'),
            at: DateTime.now().toUtc(),
          ),
        );
        await bench.sent(1);
        expect(bench.texts, ['Second.']);
      },
    );

    test('/stop ends what the owner runs with /sh', () async {
      final started = Completer<void>();
      final bench = await Bench.open(
        host: FakeHost(
          shell: FakeShell((_, cancel) async {
            started.complete();
            await cancel.whenCancelled;
            return const ShellResult(output: [], exitCode: 130);
          }),
        ),
      );
      final running = bench.channel.receive('/sh apk add git', from: 'me');
      await started.future;
      await bench.channel.receive('/stop', from: 'me');
      await running;
      await bench.sent(1);
      expect(bench.texts.single, contains('Stopped.'));
    });

    test('/stop does not wait for a download', () async {
      final bench = await Bench.open();
      final started = Completer<void>();
      final received = bench.channel.receive(
        'Look',
        files: [
          IncomingFile(
            name: 'a.mov',
            mimeType: 'video/quicktime',
            open: (cancel) async* {
              started.complete();
              await cancel.race(Completer<void>().future);
            },
          ),
        ],
      );
      await started.future;
      await bench.channel.receive('/stop');
      await received;
      await bench.sent(1);
      expect(bench.phone.model.requests, isEmpty);
    });
  });

  group('files', () {
    IncomingFile file(String name, List<int> bytes, {int? size}) =>
        IncomingFile(
          name: name,
          mimeType: 'text/plain',
          bytes: size,
          open: (_) => Stream.value(bytes),
        );

    test('are attached, and what is missing is told', () async {
      final bench = await Bench.open();
      await Future.wait([
        bench.channel.receive(
          'Read',
          files: [
            file('a.txt', [65, 66]),
          ],
        ),
        bench.channel.receive('', files: [file('b.txt', [], size: 30 << 20)]),
        bench.channel.receive(
          '',
          files: [
            IncomingFile(
              name: 'c.txt',
              mimeType: 'text/plain',
              open: (_) => Stream.error(
                const ServiceUnreachable(
                  'gone',
                  mayHaveArrived: true,
                  isLasting: true,
                ),
              ),
            ),
          ],
        ),
      ]);
      await bench.sent(1);
      final started = await bench.phone.next<TurnStarted>();
      expect(started.attachments.single.name, 'a.txt');
      final text = bench.phone.model.requests.single.messages.last.text;
      expect(text, contains('"b.txt" (text/plain, 30.0 MB): larger than'));
      expect(text, contains('"c.txt" (text/plain): the download failed'));
    });

    group('of 6 MB on mobile data', () {
      /// What the model reads about such a file, and what became of it.
      Future<({String text, int attached})> receive({
        bool isConstrained = false,
        String from = 'ana',
        String mimeType = 'text/plain',
        String? group,
        JsonMap rules = const {},
      }) async {
        final bench = await Bench.open(rules: rules);
        bench.phone.host.status = DeviceStatus(
          isMetered: true,
          isConstrained: isConstrained,
        );
        await bench.channel.receive(
          'Read',
          from: from,
          group: group,
          files: [
            IncomingFile(
              name: 'b.txt',
              mimeType: mimeType,
              bytes: 6 << 20,
              open: (_) => Stream.value([65]),
            ),
          ],
        );
        await bench.sent(1);
        final started = await bench.phone.next<TurnStarted>();
        return (
          text: bench.phone.model.requests.single.messages.last.text,
          attached: started.attachments.length,
        );
      }

      const onWiFi = 'It can be sent again when the phone is on Wi-Fi';

      test('are read when somebody who was let in sends them', () async {
        for (final from in ['ana', 'me']) {
          final got = await receive(from: from);
          expect(got.attached, 1, reason: from);
          expect(got.text, isNot(contains('limit of')), reason: from);
        }
      });

      test('are left out for a stranger and in a group', () async {
        for (final got in [
          await receive(from: 'eve', rules: {'dm_policy': 'open'}),
          await receive(
            group: 'g',
            rules: {
              'groups': {
                'g': {'enabled': true},
              },
            },
          ),
        ]) {
          expect(got.attached, 0);
          expect(got.text, contains('limit of 5 MB on mobile data. $onWiFi'));
        }
      });

      test('are left out while the phone saves data', () async {
        final got = await receive(isConstrained: true);
        expect(got.attached, 0);
        expect(
          got.text,
          contains('limit of 5 MB while the phone saves data. $onWiFi'),
        );
      });

      test('are left out when they are videos that no model watches', () async {
        final got = await receive(mimeType: 'video/mp4');
        expect(got.attached, 0);
        expect(got.text, contains(onWiFi));
      });
    });

    test('are left on the service when the network goes away', () async {
      final bench = await Bench.open();
      final started = Completer<void>();
      final file = IncomingFile(
        name: 'a.jpg',
        mimeType: 'image/jpeg',
        open: (cancel) async* {
          if (!started.isCompleted) {
            started.complete();
            await cancel.race(Completer<void>().future);
          }
          yield [1];
        },
      );
      final received = bench.channel.receive('Look', id: 'e1', files: [file]);
      final result = expectLater(received, throwsA(isA<CancelledException>()));
      await started.future;
      bench.phone.host.status = const DeviceStatus(isOnline: false);
      await result;
      expect(bench.phone.model.requests, isEmpty);
      bench.phone.host.status = const DeviceStatus();
      await bench.until(() => bench.channel.connections == 2);
      await bench.channel.connected;
      await bench.channel.receive('Look', id: 'e1', files: [file]);
      await bench.sent(1);
      final turn = await bench.phone.next<TurnStarted>();
      expect(turn.attachments, hasLength(1));
    });
  });
}
