import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

List<String> _names(Harness h) =>
    [for (final tool in h.tools.tools) tool.descriptor.name]..sort();

Map<String, Object?> _properties(Harness h, String name) =>
    h.tool(name)!.descriptor.parameters['properties']! as Map<String, Object?>;

List<String> _actions(Harness h, String name) =>
    ((_properties(h, name)['action']! as Map)['enum'] as List).cast<String>();

void main() {
  test('each system gets the tools it can have', () {
    final android = Harness();
    final iphone = Harness(isAndroid: false);

    expect(_names(android), [
      'activity',
      'alarm',
      'calendar',
      'camera',
      'clipboard',
      'compose',
      'contacts',
      'files_from_user',
      'health',
      'location',
      'media',
      'notifications',
      'notify',
      'open',
      'phone_status',
      'share',
      'signal',
    ]);
    expect(
      _names(iphone),
      [
        ...{..._names(android)}..remove('notifications'),
        'reminders',
        'run_shortcut',
      ]..sort(),
    );
    expect(_actions(android, 'alarm'), ['set', 'timer']);
    expect(_actions(iphone, 'alarm'), ['set', 'timer', 'list', 'cancel']);
    expect(_actions(android, 'open'), [
      ...['url', 'app', 'intent', 'pages', 'settings', 'map'],
    ]);
    expect(_actions(iphone, 'open'), ['url', 'settings', 'map']);
  });

  test('without reminders, descriptions say that routines remind', () {
    final android = Harness();
    final iphone = Harness(isAndroid: false);

    for (final name in ['calendar', 'alarm']) {
      expect(
        android.tool(name)!.descriptor.description,
        contains('cronjob_manage'),
      );
      expect(
        iphone.tool(name)!.descriptor.description,
        isNot(contains('cronjob_manage')),
      );
    }
  });

  test('descriptors are valid and stay small', () {
    for (final h in [Harness(), Harness(isAndroid: false)]) {
      var eager = 0;
      for (final tool in h.tools.tools) {
        final descriptor = tool.descriptor;
        expect(descriptor.name, matches(RegExp(r'^[a-z_]{1,64}$')));
        expect(['personal', 'camera', 'phone'], contains(descriptor.toolset));
        final size =
            descriptor.spec.toString().length +
            descriptor.description.length +
            descriptor.parameters.toString().length;
        expect(size, lessThan(2600), reason: descriptor.name);
        if (descriptor.isEager) eager += size;
        // The risk of the descriptor is that of the worst call.
        for (final risk in tool.actionRisks.values) {
          expect(
            risk.index,
            lessThanOrEqualTo(descriptor.risk.index),
            reason: descriptor.name,
          );
        }
        final actions = (descriptor.parameters['properties']! as Map)['action'];
        if (actions != null && tool.actionRisks.isNotEmpty) {
          for (final action in (actions as Map)['enum'] as List) {
            expect(tool.actionRisks, contains(action), reason: descriptor.name);
          }
        }
      }
      expect(eager, lessThan(6000));
    }
  });

  test('the risks follow what a call does', () {
    final h = Harness(isAndroid: false);
    ToolRisk risk(String tool, [String? action]) =>
        h.tool(tool)!.actionRisks[action] ?? h.tool(tool)!.descriptor.risk;

    expect(risk('calendar', 'events'), ToolRisk.readPrivate);
    expect(risk('calendar', 'create'), ToolRisk.write);
    expect(risk('calendar', 'delete'), ToolRisk.control);
    expect(risk('reminders', 'delete'), ToolRisk.control);
    expect(risk('contacts', 'search'), ToolRisk.readPrivate);
    expect(risk('location'), ToolRisk.readPrivate);
    expect(risk('compose'), ToolRisk.write);
    expect(risk('open', 'url'), ToolRisk.outbound);
    expect(risk('open', 'intent'), ToolRisk.outbound);
    expect(risk('open', 'pages'), ToolRisk.read);
    expect(risk('run_shortcut'), ToolRisk.outbound);
    expect(risk('alarm', 'cancel'), ToolRisk.control);
    expect(
      Harness().tool('notifications')!.actionRisks['reply'],
      ToolRisk.outbound,
    );
  });

  test('only the owner gets the tools about them', () {
    for (final h in [Harness(), Harness(isAndroid: false)]) {
      for (final tool in h.tools.tools) {
        expect(
          tool.isOwnerOnly,
          tool.descriptor.name != 'phone_status',
          reason: tool.descriptor.name,
        );
      }
    }
  });

  test('what an action needs is said by action', () {
    final h = Harness();
    bool? needsScreen(String tool, String action) =>
        h.tool(tool)!.actions[action]?.needsScreen ??
        h.tool(tool)!.descriptor.needsForeground;

    expect(needsScreen('camera', 'snap'), isTrue);
    expect(needsScreen('camera', 'photos'), isFalse);
    expect(needsScreen('clipboard', 'read'), isTrue);
    expect(needsScreen('clipboard', 'write'), isFalse);
    expect(needsScreen('notifications', 'open'), isTrue);
    expect(needsScreen('notifications', 'reply'), isFalse);
    for (final tool in h.tools.tools) {
      for (final MapEntry(key: action, value: facts) in tool.actions.entries) {
        expect(_actions(h, tool.descriptor.name), contains(action));
        // Two calls at once must not change the same thing.
        if (facts.isParallelSafe ?? false) {
          expect(
            tool.actionRisks[action]!.index,
            lessThanOrEqualTo(ToolRisk.readPrivate.index),
          );
        }
      }
    }
  });

  test('something opens from behind once the user has allowed it', () async {
    final h = Harness();
    final listening = h.tools.changes.listen((_) {});
    addTearDown(listening.cancel);
    bool needsScreen() => h.tool('open')!.descriptor.needsForeground;
    expect(needsScreen(), isTrue);
    h.phone.doors.opensFromAnywhere = true;
    // The phone says that something changed, and not what.
    h.phone.isOnScreen = !h.phone.isOnScreen;
    await pumpEventQueue();
    expect(needsScreen(), isFalse);
  });

  test('what strangers write is marked as such', () {
    final h = Harness();
    for (final name in [
      'calendar',
      'contacts',
      'camera',
      'clipboard',
      'notifications',
      'files_from_user',
    ]) {
      expect(h.tool(name)!.descriptor.hasUntrustedOutput, isTrue, reason: name);
    }
  });

  test('a permission not asked for yet keeps a tool, a denied one not', () {
    final h = Harness();
    h.phone.setPermission(PhoneAbility.calendar, PermissionState.notAsked);
    expect(h.tool('calendar')!.isAvailable, isTrue);

    h.phone.setPermission(PhoneAbility.calendar, PermissionState.denied);

    final calendar = h.tool('calendar')!;
    expect(calendar.isAvailable, isFalse);
    expect(calendar.unavailableReason, contains('settings of the phone'));
  });

  test('camera stays while the user can still choose photos', () {
    final h = Harness();
    h.phone
      ..setPermission(PhoneAbility.camera, PermissionState.denied)
      ..setPermission(PhoneAbility.photos, PermissionState.denied);

    expect(h.tool('camera')!.isAvailable, isTrue);
  });

  test('a denied tool says why when called and touches nothing', () async {
    final h = Harness();
    h.phone.setPermission(PhoneAbility.contacts, PermissionState.denied);

    final result = await h.call('contacts', {'action': 'search', 'query': 'x'});

    expect(result.isError, isTrue);
    expect(result.wasExecuted, isFalse);
    expect(result.text, contains('does not allow'));
    expect(h.phone.called, isEmpty);
  });

  test('the user is asked once, when a tool first needs it', () async {
    final h = Harness();
    h.phone.setPermission(PhoneAbility.location, PermissionState.notAsked);

    await h.ok('location', {});
    await h.ok('location', {});

    expect(h.phone.requested, [PhoneAbility.location]);
  });

  test('off screen, a question to the user is not tried', () async {
    final h = Harness();
    h.phone
      ..setPermission(PhoneAbility.location, PermissionState.notAsked)
      ..isOnScreen = false;

    expect(await h.refused('location', {}), contains('open FlutterClaw'));
    expect(h.phone.requested, isEmpty);
  });

  test('what needs the screen says so at once', () async {
    final h = Harness();
    h.phone.isOnScreen = false;

    for (final (tool, arguments) in <(String, Map<String, Object?>)>[
      ('compose', {'action': 'call', 'to': '12345'}),
      ('share', {'text': 'x'}),
      ('open', {'action': 'url', 'target': 'https://example.org'}),
      ('files_from_user', {}),
      ('camera', {'action': 'snap'}),
      ('camera', {'action': 'pick'}),
      ('clipboard', {'action': 'read'}),
      ('notifications', {'action': 'open', 'key': 'k'}),
    ]) {
      final result = await h.call(tool, arguments);
      expect(result.isError, isTrue, reason: tool);
      expect(result.wasExecuted, isFalse, reason: tool);
      expect(result.text, contains('on the screen'), reason: tool);
    }
    expect(h.phone.called, isEmpty);
    // These work in the background.
    await h.ok('camera', {'action': 'photos'});
    final written = await h.call('clipboard', {'action': 'write', 'text': 'x'});
    expect(written.isError, isFalse);
  });

  test('changes are told once per change and only while listened to', () async {
    final h = Harness();
    expect(h.phone.hasListeners, isFalse);
    var told = 0;
    final subscription = h.tools.changes.listen((_) => told++);
    await Future<void>.delayed(Duration.zero);
    expect(h.phone.hasListeners, isTrue);

    h.phone.isOnScreen = false;
    await Future<void>.delayed(Duration.zero);
    expect(told, 0, reason: 'nothing about the tools changed');

    h.phone.setPermission(PhoneAbility.calendar, PermissionState.denied);
    await Future<void>.delayed(Duration.zero);
    expect(told, 1);
    expect(h.tool('calendar')!.isAvailable, isFalse);

    await subscription.cancel();
    expect(h.phone.hasListeners, isFalse);
  });

  test('the same tool objects are offered until something changes', () {
    final h = Harness();
    final subscription = h.tools.changes.listen((_) {});
    addTearDown(subscription.cancel);

    expect(identical(h.tools.tools.first, h.tools.tools.first), isTrue);
  });

  test('unknown tools and closed providers refuse', () async {
    final h = Harness();
    expect(
      await h.refused('reminders', {'action': 'list'}),
      contains('no tool'),
    );

    await h.tools.close();

    expect(await h.refused('location', {}), contains('closing'));
    expect(h.phone.hasListeners, isFalse);
  });

  test('a surprise from the phone does not reach the model', () async {
    final h = Harness();
    h.phone.fail('readings', const FormatException('secret details'));

    final message = await h.refused('phone_status', {});

    expect(message, 'phone_status failed unexpectedly.');
  });

  test('a fake zone and the system zone agree on instants', () {
    final instant = DateTime.utc(2027, 6, 1, 12);
    final text = LocalZone.system.text(instant);
    expect(DateTime.parse(text).toUtc(), instant);
  });
}
