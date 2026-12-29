import 'package:flutter_test/flutter_test.dart';
import 'package:flutterclaw/device/speech/sound.dart';

import 'fakes.dart';

/// The sound of an iPhone that a silent sound keeps awake behind other apps.
void main() {
  late FakeSession session;

  setUp(() {
    session = FakeSession();
  });

  SoundDesk desk({bool isShared = true}) => SoundDesk(
    () async => session,
    share: isShared
        ? (use) async => session.calls.add('silence yields to ${use?.name}')
        : null,
  );

  test('the silent sound makes room before a use, and returns after', () async {
    final sound = desk();
    await sound.take(SoundUse.music);
    await sound.release(SoundUse.music);
    expect(session.calls, [
      'silence yields to music',
      'music',
      // It takes the session over, which would freeze the app if it ended.
      'silence yields to null',
    ]);
  });

  test('a call has it until the last use is over', () async {
    final sound = desk();
    await sound.take(SoundUse.call);
    await sound.take(SoundUse.music);
    await sound.release(SoundUse.music);
    expect(session.calls.toSet(), isNot(contains('silence yields to null')));
    expect(session.calls.last, contains('call'));
    await sound.release(SoundUse.call);
    expect(session.calls.last, 'silence yields to null');
  });

  test('without one the sound goes back to other apps', () async {
    final sound = desk(isShared: false);
    await sound.take(SoundUse.music);
    await sound.release(SoundUse.music);
    expect(session.calls, ['music', 'back']);
  });
}
