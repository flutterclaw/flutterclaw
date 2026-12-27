import 'package:fc_core/fc_core.dart';
import 'package:fc_hermes/fc_hermes.dart';
import 'package:test/test.dart';

HermesFrame _frame(
  String type, {
  int? seq,
  String? epoch,
  int? generation,
  int? authority,
  JsonMap payload = const {'text': 'x'},
}) => HermesFrame.decode({
  'type': type,
  'session_id': 's',
  'seq': ?seq,
  'replay_epoch': ?epoch,
  'execution_generation': ?generation,
  'authority_epoch': ?authority,
  'payload': payload,
})!;

MessageDeltaEvent _delta(String? text, {int? segment, int? offset}) =>
    _frame(
          'message.delta',
          payload: {'text': text, 'segment': ?segment, 'offset': ?offset},
        ).event
        as MessageDeltaEvent;

void main() {
  group('SessionCursor', () {
    test('accepts numbers that jump and refuses repeats', () {
      final cursor = SessionCursor();
      expect(cursor.admit(_frame('notice', seq: 3)), FrameVerdict.accept);
      expect(cursor.admit(_frame('notice', seq: 9)), FrameVerdict.accept);
      expect(cursor.admit(_frame('notice', seq: 9)), FrameVerdict.duplicate);
      expect(cursor.admit(_frame('notice', seq: 4)), FrameVerdict.duplicate);
      expect(cursor.sequence, 9);
    });

    test('accepts frames without a number', () {
      final cursor = SessionCursor(sequence: 5);
      expect(cursor.admit(_frame('notice')), FrameVerdict.accept);
      expect(cursor.sequence, 5);
    });

    test('another epoch does not move it', () {
      final cursor = SessionCursor(sequence: 5, epoch: 'a');
      expect(
        cursor.admit(_frame('notice', seq: 6, epoch: 'b')),
        FrameVerdict.newEpoch,
      );
      expect(cursor.sequence, 5);
      expect(cursor.epoch, 'a');
    });

    test('drops late text of a replaced turn but not its settled cards', () {
      final cursor = SessionCursor()
        ..admit(_frame('message.start', seq: 1, generation: 2));
      expect(
        cursor.admit(_frame('message.delta', seq: 2, generation: 1)),
        FrameVerdict.superseded,
      );
      expect(
        cursor.admit(_frame('approval.settled', seq: 3, generation: 1)),
        FrameVerdict.accept,
      );
      expect(cursor.sequence, 3);
    });

    test('turns are numbered anew by another authority', () {
      final cursor = SessionCursor()
        ..admit(_frame('message.start', seq: 1, generation: 7, authority: 1));
      expect(
        cursor.admit(
          _frame('message.start', seq: 2, generation: 1, authority: 2),
        ),
        FrameVerdict.accept,
      );
    });

    test('a snapshot moves it forward only, except to another epoch', () {
      final cursor = SessionCursor(sequence: 8, epoch: 'a')
        ..moveTo(sequence: 5, epoch: 'a');
      expect(cursor.sequence, 8);
      cursor.moveTo(sequence: 2, epoch: 'b');
      expect((cursor.sequence, cursor.epoch), (2, 'b'));
    });
  });

  group('SegmentAssembler', () {
    test('joins text without offsets', () {
      final assembler = SegmentAssembler();
      expect(assembler.add(_delta('Hel'))!.text, 'Hel');
      expect(assembler.add(_delta('lo'))!.text, 'lo');
      expect(assembler.length, 5);
    });

    test('takes only the new part of an overlapping replay', () {
      final assembler = SegmentAssembler()
        ..add(_delta('Hello', segment: 0, offset: 0));
      final next = assembler.add(_delta('lo world', segment: 0, offset: 3))!;
      expect(next.text, ' world');
      expect(next.isIncomplete, isFalse);
      expect(assembler.add(_delta('Hello', segment: 0, offset: 0)), isNull);
    });

    test('counts UTF-16 units', () {
      final assembler = SegmentAssembler()
        ..add(_delta('a\u{1F600}', segment: 0, offset: 0));
      expect(assembler.length, 3);
      expect(
        assembler.add(_delta('\u{1F600}b', segment: 0, offset: 1))!.text,
        'b',
      );
    });

    test('reports a hole', () {
      final assembler = SegmentAssembler()
        ..add(_delta('ab', segment: 0, offset: 0));
      final next = assembler.add(_delta('ef', segment: 0, offset: 4))!;
      expect(next.isIncomplete, isTrue);
      expect(assembler.length, 6);
    });

    test('a boundary starts a segment with the next text', () {
      final assembler = SegmentAssembler()..add(_delta('before'));
      expect(assembler.add(_delta(null)), isNull);
      final next = assembler.add(_delta('after'))!;
      expect(next.startsSegment, isTrue);
      expect(next.segment, 1);
      expect(assembler.add(_delta('!'))!.startsSegment, isFalse);
    });

    test('ignores text of a segment that is over', () {
      final assembler = SegmentAssembler()
        ..add(_delta('one', segment: 0, offset: 0))
        ..add(_delta('two', segment: 1, offset: 0));
      expect(assembler.add(_delta('one!', segment: 0, offset: 0)), isNull);
    });
  });
}
