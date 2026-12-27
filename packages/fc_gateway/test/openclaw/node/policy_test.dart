import 'package:fc_gateway/src/openclaw/node/command_policy.dart';
import 'package:fc_gateway/src/openclaw/node/surface.dart';
import 'package:test/test.dart';

import 'gwn_nodes.dart';

void main() {
  group('the platform of a node', () {
    test('is read from the labels the apps send', () {
      expect(nodePlatformOf('android', 'Android'), NodePlatform.android);
      expect(nodePlatformOf('iOS 26.1.0', 'iPhone'), NodePlatform.ios);
      expect(nodePlatformOf('iPadOS 26.0', 'iPad'), NodePlatform.ios);
      expect(nodePlatformOf('macOS 26.1.0', 'Mac'), NodePlatform.macos);
      expect(nodePlatformOf('linux', 'Linux'), NodePlatform.linux);
      expect(
        nodePlatformOf('Android 16 (SDK 36)', 'Android'),
        NodePlatform.android,
      );
    });

    test('is unknown when label and family do not fit', () {
      expect(nodePlatformOf('ios', 'Android'), NodePlatform.unknown);
      expect(nodePlatformOf('linux', null), NodePlatform.unknown);
      expect(nodePlatformOf('iOS 26.1.0', 'Android'), NodePlatform.unknown);
      expect(nodePlatformOf('ios something', 'iPhone'), NodePlatform.unknown);
    });
  });

  group('a new surface', () {
    Reconciliation first({
      CommandPolicy policy = const CommandPolicy(),
      bool silent = false,
      String platform = 'android',
    }) => reconcile(
      declaration: NodeDeclaration.ofConnect('n1', androidConnect),
      policy: policy,
      approved: null,
      pending: null,
      now: DateTime.utc(2027),
      newRequestId: () => 'request-1',
      isPairedWithoutAsking: silent,
    );

    test('leaves out dangerous commands until the owner allows them', () {
      final result = first();

      expect(result.declared.commands, isNot(contains('camera.snap')));
      expect(result.declared.commands, isNot(contains('contacts.add')));
      expect(result.declared.commands, contains('camera.list'));
      expect(result.declared.commands, contains('talk.ptt.start'));
      // The camera can still be listed, so the capability stays.
      expect(result.declared.caps, contains('camera'));
      expect(result.effective.commands, isEmpty);
      expect(result.pending!.requiredScopes, [
        'operator.pairing',
        'operator.write',
      ]);

      final allowed = first(
        policy: const CommandPolicy(allow: {'camera.snap'}),
      );
      expect(allowed.declared.commands, contains('camera.snap'));
    });

    test('is approved at once after pairing with a setup code', () {
      final result = first(silent: true);

      expect(result.pending, isNull);
      expect(result.isAutoApproved, isTrue);
      expect(result.effective.sameAs(result.declared), isTrue);
    });

    test('shows only the permissions that are off while it waits', () {
      expect(first().effective.permissions, {
        'contactsWrite': false,
        'smsSend': false,
      });
    });

    test('keeps its request id until the surface changes', () {
      final pending = first().pending!;
      Reconciliation again(Map<String, Object?> connect) => reconcile(
        declaration: NodeDeclaration.ofConnect('n1', connect),
        policy: const CommandPolicy(),
        approved: null,
        pending: pending,
        now: DateTime.utc(2027, 1, 2),
        newRequestId: () => 'request-2',
      );

      final same = again(androidConnect);
      expect(same.pending!.requestId, 'request-1');
      expect(same.isNewRequest, isFalse);

      final more = again({
        ...androidConnect,
        'caps': ['device', 'sms'],
      });
      expect(more.pending!.requestId, 'request-2');
      expect(more.isNewRequest, isTrue);
    });
  });

  test('a permission granted later asks again, one taken away does not', () {
    const approved = NodeSurface(
      commands: ['device.info'],
      permissions: {'camera': false},
    );
    const granted = NodeSurface(
      commands: ['device.info'],
      permissions: {'camera': true},
    );

    expect(approved.covers(granted), isFalse);
    expect(effectiveSurface(approved, granted).permissions, {'camera': false});
    expect(granted.covers(approved), isTrue);
  });

  test('a refusal says which rule it was', () {
    const policy = CommandPolicy(deny: {'location.get'});
    const node = NodeTraits(
      platform: 'android',
      deviceFamily: 'Android',
      commands: ['device.info', 'location.get'],
    );

    expect(policy.refusalOf('device.info', node), isNull);
    expect(
      policy.refusalOf('location.get', node),
      CommandRefusal.notAllowlisted,
    );
    expect(
      policy.explain(CommandRefusal.notAllowlisted, 'location.get', 'android'),
      'node command not allowed: "location.get" is blocked by '
      'gateway.nodes.commands.deny',
    );
    expect(
      policy.explain(CommandRefusal.notAllowlisted, 'camera.snap', 'android'),
      'node command not allowed: "camera.snap" requires explicit '
      'gateway.nodes.commands.allow opt-in',
    );
    expect(policy.refusalOf('camera.list', node), CommandRefusal.notDeclared);
    expect(
      policy.refusalOf(
        'device.info',
        const NodeTraits(platform: 'android', deviceFamily: 'Android'),
      ),
      CommandRefusal.noneDeclared,
    );
  });

  test('a desktop node gets host commands only for what was approved', () {
    const policy = CommandPolicy();
    const declaring = NodeTraits(
      platform: 'linux',
      deviceFamily: 'Linux',
      commands: ['system.run'],
    );
    const empty = NodeTraits(platform: 'linux', deviceFamily: 'Linux');

    expect(policy.invokable(empty), isNot(contains('system.run')));
    expect(policy.invokable(declaring), contains('system.run'));
    expect(pairApprovalScopes(['system.run']), [
      'operator.pairing',
      'operator.admin',
    ]);
  });
}
