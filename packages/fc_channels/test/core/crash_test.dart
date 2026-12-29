import 'package:fc_channels/fc_channels.dart';
import 'package:fc_channels/testing.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:fc_runtime/testing.dart';
import 'package:test/test.dart';

import 'support/bench.dart';

const Duration _tick = Duration(milliseconds: 1);

/// Ends the process at many moments of the same conversation, and looks at what
/// the person in the chat sees in the end.
void main() {
  for (final delay in [0, 2, 4, 6, 8, 10, 12, 15, 18, 22, 27, 35]) {
    test('the process ends ${delay}ms after a message', () async {
      final bench = await Bench.open(
        channel: FakeChannel(
          traits: const ChannelTraits(
            directPreview: PreviewSupport.message,
            previewInterval: _tick,
          ),
        ),
      );
      final FakeChannel(:log, :receive) = bench.channel;
      bench.phone.model
        ..calls('todo_list', {}, 'Let me look.')
        ..says('Here it is, all of it.', chunk: 4, pause: _tick);
      final parts = [receive('Look', id: 'e1'), receive('at this', id: 'e2')];
      for (final part in parts) {
        part.ignore();
      }
      await Future<void>.delayed(Duration(milliseconds: delay));
      bench.phone.model.otherwise = ScriptedModel.saying(
        'Here it is, all of it.',
      );
      await bench.crash();
      // The service did not hear that we got them, and repeats them slowly.
      await bench.channel.receive('Look', id: 'e1');
      await bench.channel.receive('at this', id: 'e2');

      final runtime = bench.phone.runtime;
      bool isUncertain() => runtime.deliveries.open.any(
        (delivery) => delivery.status == DeliveryStatus.unknown,
      );
      await bench.until(
        () =>
            runtime.sessions.active.isEmpty &&
            runtime.deliveries.open.every(
              (delivery) => delivery.status == DeliveryStatus.unknown,
            ),
      );
      await pumpEventQueue();

      final session = runtime.sessions.findByKey(
        'agent:default:telegram:direct:ana',
      )!;
      final asked = bench.phone
          .transcript(session.id)
          .where((line) => line.startsWith('user: '))
          .join('\n')
          .replaceAll('user: ', '');
      expect(asked, 'Look\nat this', reason: 'each part once, in order');
      // One answer for one prompt; two when the parts became two.
      final prompts = bench.phone
          .transcript(session.id)
          .where((line) => line.startsWith('user: '))
          .length;
      final answers = bench.texts.where(
        (text) => text == 'Here it is, all of it.',
      );
      final isAnswerUncertain = runtime.deliveries.open.any(
        (delivery) => delivery.message.text == 'Here it is, all of it.',
      );
      expect(answers.length, isAnswerUncertain ? prompts - 1 : prompts);
      // What was said along the way is never said twice.
      expect(
        bench.texts.where((text) => text == 'Let me look.').length,
        lessThanOrEqualTo(1),
      );

      // No half answer stays in the chat.
      if (!isUncertain()) {
        final left = {
          for (final line in log)
            if (line.startsWith('preview ')) line.split(' ')[1].split(':')[0],
        };
        for (final line in log) {
          if (line.startsWith('drop ')) left.remove(line.split(' ')[1]);
        }
        left.removeAll(bench.channel.sentPreviews);
        expect(left, isEmpty);
      }
    });
  }
}
