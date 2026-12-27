import 'dart:async';
import 'dart:math';

import 'package:fc_channels/fc_channels.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:logging/logging.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

/// Everything that can happen to a connection, in random orders and without
/// waiting for the step before.
void main() {
  for (var seed = 1; seed <= 6; seed++) {
    test('any order of changes ends in the right state ($seed)', () async {
      final random = Random(seed);
      final mistakes = <String>[];
      // Two connections at once would be one.
      final log = Logger.root.onRecord
          .where((record) => record.level >= Level.SEVERE)
          .listen((record) => mistakes.add(record.message));
      addTearDown(log.cancel);
      final bench = await Bench.open();
      final Bench(:hub, :channel, :phone) = bench;
      final work = <Future<void>>[];
      var tokens = 0;

      void step() {
        switch (random.nextInt(10)) {
          case 0:
            work.add(hub.suspend());
          case 1:
            work.add(hub.resume());
          case 2:
            work.add(hub.sync(budget: const Duration(milliseconds: 5)));
          case 3:
            work.add(hub.setEnabled('telegram', enabled: random.nextBool()));
          case 4:
            work.add(
              hub.configure('telegram', secrets: {'token': 't${tokens++}'}),
            );
          case 5:
            channel.fail(const ChannelProblem.passing('lost'));
          case 6:
            channel.connectProblem = random.nextBool()
                ? const ChannelProblem.passing('down')
                : null;
          case 7:
            phone.host.status = DeviceStatus(
              isOnline: random.nextBool(),
              isForeground: random.nextBool(),
            );
          case 8:
            if (channel.isRunning) {
              work.add(channel.receive('Hi').then((_) {}, onError: (_) {}));
            }
          case 9:
            work.add(
              hub
                  .send(
                    const OutgoingMessage(
                      target: DeliveryTarget(
                        channel: 'telegram',
                        chatId: 'ana',
                      ),
                      text: 'x',
                    ),
                  )
                  .then((_) {}),
            );
        }
      }

      for (var i = 0; i < 80; i++) {
        step();
        if (random.nextInt(4) == 0) {
          await pumpEventQueue(times: random.nextInt(4));
        }
      }
      await Future.wait(work).timeout(const Duration(seconds: 25));

      channel.connectProblem = null;
      phone.host.status = const DeviceStatus();
      await hub.setEnabled('telegram', enabled: true);
      await hub.resume();
      await bench.until(() => channel.isRunning && hub.canSend('telegram'));
      expect(bench.view.state, 'connected');
      expect(
        channel.opened.last.secrets['token'],
        tokens == 0 ? 'good' : 't${tokens - 1}',
      );

      await hub.suspend();
      expect(channel.isRunning, isFalse);
      await hub.close();
      await hub.resume();
      await pumpEventQueue();
      expect(channel.isRunning, isFalse);
      expect(mistakes, isEmpty);
    });
  }
}
