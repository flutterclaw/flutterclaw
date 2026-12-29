import 'dart:convert';

import 'package:fc_core/fc_core.dart';
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_phone/testing.dart';
import 'package:test/test.dart';

import 'support/lending_kit.dart';
import 'support/loans_kit.dart';
import 'support/node_bench.dart';

void main() {
  late LoansKit kit;
  late NodeBench node;

  Future<void> open({
    bool isAndroid = false,
    LendingRules? rules,
    void Function(FakePhone phone)? prepare,
    LocalZone zone = LocalZone.system,
  }) async {
    kit = await LoansKit.create(
      isAndroid: isAndroid,
      rules: rules ?? everythingOn(),
      prepare: prepare,
      zone: zone,
    );
    node = await NodeBench.open(kit);
  }

  group('declares', () {
    test('what an iPhone can do', () async {
      await open();
      final connect = node.connects.single;
      expect(connect['commands'], [
        'calendar.add',
        'calendar.events',
        'camera.clip',
        'camera.list',
        'camera.snap',
        'contacts.add',
        'contacts.search',
        'device.info',
        'device.status',
        'location.get',
        'motion.activity',
        'motion.pedometer',
        'photos.latest',
        'reminders.add',
        'reminders.list',
        'system.notify',
      ]);
      expect(connect['permissions'], {
        'camera': true,
        'location': true,
        'photos': true,
        'motion': true,
        'contacts': true,
        'calendar': true,
        'reminders': true,
      });
    });

    test('what an Android phone can do, and its words', () async {
      await open(
        isAndroid: true,
        prepare: (phone) => phone
          ..setPermission(PhoneAbility.location, PermissionState.limited)
          ..setPermission(PhoneAbility.contacts, PermissionState.notAsked),
      );
      final connect = node.connects.single;
      expect(
        connect['commands'],
        allOf(
          containsAll([
            'device.apps',
            'device.permissions',
            'device.health',
            'notifications.list',
            'notifications.actions',
            'contacts.search',
          ]),
          isNot(contains('reminders.list')),
          isNot(contains('system.run')),
        ),
      );
      expect(connect['permissions'], {
        'camera': true,
        'location': true,
        'locationPrecise': false,
        'photos': true,
        'motion': true,
        'contactsRead': false,
        'contactsWrite': false,
        'calendarRead': true,
        'calendarWrite': true,
        'notifications': true,
        'notificationListener': true,
      });
    });

    test('halves of an ability on their own', () async {
      await open(
        rules: rulesWith({
          PhoneAbility.calendar: const AbilityAccess(look: Access.ask),
        }),
      );
      expect(node.connects.single['commands'], ['calendar.events']);
      expect(node.connects.single['permissions'], {'calendar': true});
    });

    test('what is switched off is gone at once', () async {
      await open();
      await kit.setRules(rulesWith({PhoneAbility.status: AbilityAccess.ask}));
      expect(await node.error('contacts.search'), {
        'code': 'INVALID_REQUEST',
        'message': 'unknown command',
      });
    });
  });

  group('device', () {
    test('info and status', () async {
      await open();
      expect(await node.data('device.info'), {
        'deviceName': 'Test phone',
        'modelIdentifier': 'iPhone 17',
        'systemName': 'iOS',
        'systemVersion': '26.1',
        'appVersion': '2.0.0',
        'appBuild': '100',
        'locale': 'en-US',
      });
      kit.phone.state = PhoneReadings(
        network: PhoneNetwork.cellular,
        battery: 0.5,
        isCharging: true,
        isMetered: true,
        heat: Heat.hot,
        storageTotal: 100,
        storageFree: 40,
        upSince: kit.clock.now().subtract(const Duration(hours: 1)),
      );
      expect(await node.data('device.status'), {
        'battery': {
          'level': 0.5,
          'levelPercent': 50,
          'state': 'charging',
          'lowPowerModeEnabled': false,
        },
        'thermal': {'state': 'serious'},
        'storage': {'totalBytes': 100, 'freeBytes': 40, 'usedBytes': 60},
        'network': {
          'status': 'satisfied',
          'isExpensive': true,
          'isConstrained': false,
          'interfaces': ['cellular'],
        },
        'uptimeSeconds': 3600,
      });
    });

    test('health, permissions and apps of Android', () async {
      await open(isAndroid: true);
      final health = await node.data('device.health');
      expect(health.requireObject('memory')['pressure'], 'normal');
      expect(health.requireObject('power')['dozeModeEnabled'], isFalse);
      final permissions = (await node.data('device.permissions'))
          .requireObject('permissions');
      expect(permissions.keys, {
        'calendar',
        'contacts',
        'location',
        'motion',
        'photos',
        'camera',
        'notificationListener',
        'notifications',
      });
      expect(permissions['camera'], {'status': 'granted', 'promptable': false});
      final all = await node.data('device.apps');
      expect(all['visibility'], 'launcher');
      expect(all['count'], all['totalMatched']);
      final one = await node.data('device.apps', {
        'limit': 1,
        'includeNonLaunchable': true,
      });
      expect(one.list('apps').length, lessThanOrEqualTo(1));
      expect(one['visibility'], 'android-visible');
      kit.phone.apps.installed.add(
        const PhoneApp(
          id: 'com.hidden',
          name: 'Hidden',
          isSystem: true,
          hasIcon: false,
        ),
      );
      final shown = await node.data('device.apps', {'includeSystem': true});
      expect('$shown', isNot(contains('com.hidden')));
      final every = await node.data('device.apps', {
        'includeSystem': true,
        'includeNonLaunchable': true,
      });
      expect(
        every.objects('apps').singleWhere((it) => it['label'] == 'Hidden'),
        allOf(containsPair('launchable', false), containsPair('system', true)),
      );
    });
  });

  group('pictures', () {
    test('a picture is shown to be taken, sent and deleted', () async {
      await open();
      expect(await node.data('camera.list'), {
        'devices': [
          for (final side in ['front', 'back'])
            {
              'id': side,
              'name': side == 'front' ? 'Front camera' : 'Back camera',
              'position': side,
              'deviceType': 'builtInWideAngleCamera',
            },
        ],
      });
      final photo = await node.data('camera.snap', {'deviceId': 'back'});
      expect(photo['format'], 'jpg');
      expect((photo['width'], photo['height']), (1200, 1600));
      expect(base64Decode(photo.requireStr('base64')), isNotEmpty);
      final call = kit.phone.calls.last;
      expect(call.arguments['askedBy'], 'agents on studio');
      expect(call.arguments['side'], CameraSide.back);
      await node.data('camera.snap');
      expect(kit.phone.calls.last.arguments['side'], CameraSide.front);
      final clip = await node.data('camera.clip', {'durationMs': 2000});
      expect(clip['format'], 'mp4');
      expect(clip['durationMs'], 2000);
      expect(clip['hasAudio'], isTrue);
    });

    test('errors of the camera', () async {
      await open();
      expect(
        await node.code('camera.snap', {'deviceId': 'usb'}),
        'INVALID_REQUEST',
      );
      kit.phone.fail(
        'camera.snap',
        const PhoneUnavailable(Obstacle.busy, 'In use.'),
        times: 1,
      );
      expect(await node.code('camera.snap'), 'CAMERA_BUSY');
      kit.phone.setPermission(PhoneAbility.camera, PermissionState.denied);
      expect(await node.error('camera.snap'), {
        'code': 'CAMERA_PERMISSION_REQUIRED',
        'message': contains('settings'),
        'details': {
          'capabilities': ['camera'],
          'state': 'denied',
        },
      });
      node.node.isForeground = false;
      expect(await node.code('camera.snap'), 'NODE_BACKGROUND_UNAVAILABLE');
    });

    test('a request that is withdrawn stops the camera', () async {
      await open();
      final held = kit.phone.hold('camera.snap');
      final id = node.send('camera.snap');
      await until(() => kit.phone.called.contains('camera.snap'));
      node.withdraw(id);
      await settle();
      expect((await kit.history).single.outcome, LendingOutcome.failed);
      held.complete();
      await settle();
    });

    test('photos of the library', () async {
      await open();
      final photos = (await node.data('photos.latest', {
        'limit': 2,
      })).objects('photos');
      expect(photos, hasLength(2));
      expect(photos.first['format'], 'jpeg');
      expect(photos.first['createdAt'], '2027-01-04T09:00:00.000Z');
    });
  });

  group('place and movement', () {
    test('a position, exact or rough', () async {
      await open();
      expect(await node.data('location.get'), {
        'lat': 52.520008,
        'lon': 13.404954,
        'accuracyMeters': 8.0,
        'timestamp': '2027-01-04T09:00:00.000Z',
        'isPrecise': true,
      });
      final rough = await node.data('location.get', {
        'desiredAccuracy': 'coarse',
      });
      expect(rough['isPrecise'], isFalse);
      expect(rough['accuracyMeters'], 2000);
      expect(rough['lat'], isNot(52.520008));
    });

    test('its errors', () async {
      await open();
      kit.phone.locator.place = null;
      expect(await node.code('location.get'), 'LOCATION_UNAVAILABLE');
      kit.phone.fail(
        'locator.current',
        const PhoneUnavailable(Obstacle.switchedOff, 'Switched off.'),
      );
      expect(await node.code('location.get'), 'LOCATION_DISABLED');
      kit.phone
        ..setPermission(PhoneAbility.location, PermissionState.notAsked)
        ..isOnScreen = false;
      final error = await node.error('location.get');
      expect(error['code'], 'LOCATION_PERMISSION_REQUIRED');
      expect(error.requireObject('details')['state'], 'not-determined');
    });

    test('activities and steps', () async {
      await open();
      final start = DateTime.utc(2027, 1, 4, 6);
      kit.phone.motion.spans.add(
        MotionSpan(
          Period(start, start.add(const Duration(minutes: 20))),
          MotionKind.driving,
        ),
      );
      kit.phone.motion.counted.add((at: start, count: 1200));
      const range = {
        'startISO': '2027-01-04T00:00:00Z',
        'endISO': '2027-01-04T09:00:00Z',
      };
      final activity = (await node.data(
        'motion.activity',
        range,
      )).objects('activities').single;
      expect(activity['isAutomotive'], isTrue);
      expect(activity['isWalking'], isFalse);
      expect(await node.data('motion.pedometer', range), {
        ...range.map(
          (key, value) => MapEntry(key, value.replaceFirst('Z', '.000Z')),
        ),
        'steps': 1200,
      });
      expect(
        await node.code('motion.pedometer', {
          'startISO': '2020-01-01T00:00:00Z',
        }),
        'PEDOMETER_RANGE_UNAVAILABLE',
      );
    });
  });

  group('people', () {
    test('finds and adds', () async {
      await open();
      kit.phone.contacts.add(
        'Ann',
        familyName: 'Lee',
        company: 'Acme',
        phones: const [Labeled('+1 555 0100')],
      );
      final found = (await node.data('contacts.search')).objects('contacts');
      expect(found.single, {
        'identifier': kit.phone.contacts.all.single.id,
        'displayName': 'Ann Lee',
        'givenName': 'Ann',
        'familyName': 'Lee',
        'organizationName': 'Acme',
        'phoneNumbers': ['+1 555 0100'],
        'emails': <Object?>[],
      });
      final same = await node.data('contacts.add', {
        'givenName': 'Anna',
        'phoneNumbers': ['+1 (555) 0100'],
      });
      expect(
        same.requireObject('contact')['identifier'],
        found.single['identifier'],
      );
      final added = await node.data('contacts.add', {
        'displayName': 'Bo',
        'emails': ['bo@example.org'],
      });
      expect(added.requireObject('contact')['displayName'], 'Bo');
      expect(kit.phone.contacts.all, hasLength(2));
      expect(await node.code('contacts.add'), 'CONTACTS_INVALID');
      expect(
        await node.code('contacts.add', {'givenName': 'x' * 400}),
        'CONTACTS_INVALID',
      );
    });

    test('who may only add does not learn who is there', () async {
      await open(
        rules: rulesWith({
          PhoneAbility.contacts: const AbilityAccess(change: Access.on),
        }),
      );
      kit.phone.contacts.add('Ann', phones: const [Labeled('15550100')]);
      final same = await node.data('contacts.add', {
        'givenName': 'X',
        'phoneNumbers': ['1 555 0100'],
      });
      expect(same.requireObject('contact')['displayName'], 'X');
    });
  });

  group('calendar and reminders', () {
    test('events of the next week and new ones', () async {
      await open();
      kit.phone.calendars
        ..add('Dentist', DateTime.utc(2027, 1, 5, 9))
        ..add('Later', DateTime.utc(2027, 2, 5, 9));
      final events = (await node.data('calendar.events')).objects('events');
      expect(events.single['title'], 'Dentist');
      expect(events.single['startISO'], '2027-01-05T09:00:00.000Z');
      expect(events.single['calendarTitle'], 'Personal');
      final added = (await node.data('calendar.add', {
        'title': 'Lunch',
        'startISO': '2027-01-06T12:00:00Z',
        'endISO': '2027-01-06T13:00:00Z',
        'calendarTitle': 'personal',
      })).requireObject('event');
      expect(added['title'], 'Lunch');
      const event = {
        'title': 'x',
        'startISO': '2027-01-06T12:00:00Z',
        'endISO': '2027-01-06T13:00:00Z',
      };
      expect(
        await node.code('calendar.add', {...event, 'calendarId': 'nope'}),
        'CALENDAR_NOT_FOUND',
      );
      expect(
        await node.code('calendar.add', {...event, 'title': 'x' * 2000}),
        'CALENDAR_INVALID',
      );
      expect(
        await node.code('calendar.events', {
          'startISO': '2027-01-06T12:00:00Z',
          'endISO': '2027-01-05T12:00:00Z',
        }),
        'CALENDAR_INVALID',
      );
    });

    test('whole days are days of the phone', () async {
      await open(zone: const Berlin());
      await node.data('calendar.add', {
        'title': 'Trip',
        'isAllDay': true,
        'startISO': '2027-03-28T10:00:00+02:00',
        'endISO': '2027-03-28T12:00:00+02:00',
      });
      final event = kit.phone.calendars.all.single;
      expect(event.isAllDay, isTrue);
      expect(event.start, DateTime.utc(2027, 3, 27, 23));
      // A day of 23 hours.
      expect(event.end, DateTime.utc(2027, 3, 28, 22));
    });

    test('reminders', () async {
      await open();
      final added = (await node.data('reminders.add', {
        'title': 'Pay',
        'dueISO': '2027-01-06T12:00:00Z',
        'notes': 'Rent',
        'listName': 'reminders',
      })).requireObject('reminder');
      expect(added, {
        'identifier': isNotEmpty,
        'title': 'Pay',
        'completed': false,
        'dueISO': '2027-01-06T12:00:00.000Z',
        'listName': 'Reminders',
        'notes': 'Rent',
      });
      kit.phone.reminders.add('Done', completedAt: DateTime.utc(2027));
      expect(
        (await node.data('reminders.list')).objects('reminders'),
        hasLength(1),
      );
      expect(
        (await node.data('reminders.list', {
          'status': 'all',
        })).objects('reminders'),
        hasLength(2),
      );
      expect(
        await node.code('reminders.add', {'title': 'x', 'listId': 'nope'}),
        'REMINDERS_LIST_NOT_FOUND',
      );
    });
  });

  group('notifications', () {
    test('shows one', () async {
      await open();
      await node.data('system.notify', {'title': 'Hi', 'body': 'There'});
      expect(kit.phone.doors.notices.single.title, 'Hi');
      expect(kit.phone.doors.notices.single.askedBy, 'agents on studio');
      kit.phone.setPermission(PhoneAbility.notices, PermissionState.denied);
      expect(
        await node.code('system.notify', {'title': 'Hi'}),
        'NOT_AUTHORIZED',
      );
    });

    test('of other apps', () async {
      await open(isAndroid: true);
      final notice = kit.phone.notifications.add(
        'Chat',
        packageName: 'org.example.chat',
        title: 'Ann',
        text: 'Hello?',
        canReply: true,
      );
      final list = await node.data('notifications.list');
      expect(list['enabled'], isTrue);
      expect(list.objects('notifications').single, {
        'key': notice.key,
        'packageName': 'org.example.chat',
        'postTimeMs': kit.clock.now().millisecondsSinceEpoch,
        'isOngoing': false,
        'isClearable': true,
        'title': 'Ann',
        'text': 'Hello?',
      });
      expect(
        await node.data('notifications.actions', {
          'key': notice.key,
          'action': 'reply',
          'replyText': 'Yes',
        }),
        {'ok': true, 'key': notice.key, 'action': 'reply'},
      );
      expect(kit.phone.notifications.replies.single.text, 'Yes');
      expect(
        (await kit.history).first.request.detail,
        allOf(contains('Chat'), contains('Yes')),
      );
      expect(
        await node.code('notifications.actions', {
          'key': 'gone',
          'action': 'dismiss',
        }),
        'UNAVAILABLE',
      );
      kit.phone.setPermission(
        PhoneAbility.notifications,
        PermissionState.denied,
      );
      expect(await node.data('notifications.list'), {
        'enabled': false,
        'connected': false,
        'count': 0,
        'notifications': <Object?>[],
      });
    });
  });

  test('the user is asked, with the chat it comes from', () async {
    await open(rules: everythingOn(access: Access.ask));
    final id = node.send('contacts.search', {'query': 'Ann'});
    await until(() => kit.user.cards.isNotEmpty);
    final request = kit.user.card.request;
    expect(request.borrower, const Borrower('studio', null));
    expect(request.detail, 'Ann');
    expect(request.chatId, 'agent:main:main');
    kit.user.card.answer(LendingAnswer.refuse);
    await until(() => node.results.containsKey(id));
    expect(node.results[id]!.requireObject('error'), {
      'code': 'UNAVAILABLE',
      'message': contains('said no'),
    });
    expect(kit.phone.called, isNot(contains('contacts.search')));
  });
}
