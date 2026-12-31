import 'package:fc_phone/fc_phone.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

/// A permission that is missing while nobody looks at the app, as for a question
/// from a messenger.
void main() {
  test('the phone is told, and the agent gets the steps', () async {
    final wanted = <PhoneAbility>[];
    final h = Harness(onWanted: wanted.add);
    h.phone
      ..isOnScreen = false
      ..setPermission(PhoneAbility.health, PermissionState.notAsked);

    final result = await h.call('health', {'action': 'summary'});

    expect(wanted, [PhoneAbility.health]);
    expect(result.isError, isTrue);
    expect(result.text, contains('1. Open FlutterClaw'));
    expect(h.phone.requested, isEmpty);
  });
}
