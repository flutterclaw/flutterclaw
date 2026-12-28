import 'package:fc_openclaw/fc_openclaw.dart';
import 'package:test/test.dart';

void main() {
  Matcher failsWith(String code) =>
      throwsA(isA<NodeCommandException>().having((e) => e.code, 'code', code));

  test('every command is listed once', () {
    final names = [for (final o in NodeOperations.all) o.name];
    expect(names.toSet(), hasLength(names.length));
    for (final operation in NodeOperations.all) {
      expect(operation.platforms.containsAll(operation.foregroundOn), isTrue);
    }
  });

  test('the owner of the gateway has to allow these', () {
    expect(
      {
        for (final o in NodeOperations.all)
          if (o.needsAllowlist) o.name,
      },
      {
        'camera.snap',
        'camera.clip',
        'screen.record',
        'contacts.add',
        'calendar.add',
        'reminders.add',
        'sms.send',
        'sms.search',
        'system.run',
        'system.run.prepare',
        'system.which',
      },
    );
  });

  group('parameters', () {
    test('out of range are moved into it', () {
      final query = NodeOperations.contactsSearch.decode({'limit': 5000});
      expect(query.limit, 200);
      final location = NodeOperations.locationGet.decode({
        'timeoutMs': 5,
        'desiredAccuracy': 'balanced',
        'maxAgeMs': 60000,
      });
      expect(location.timeout, const Duration(seconds: 1));
      expect(location.accuracy, LocationAccuracy.balanced);
      expect(location.maxAge, const Duration(minutes: 1));
      final clip = NodeOperations.cameraClip.decode({'durationMs': 1e9});
      expect(clip.duration, const Duration(minutes: 1));
      final photos = NodeOperations.photosLatest.decode({'maxWidth': 1});
      expect(photos.maxWidth, 240);
    });

    test('have the defaults of the official apps', () {
      final snap = NodeOperations.cameraSnap.decode({});
      expect(snap.maxWidth, 1600);
      expect(snap.facing, isNull);
      expect(NodeOperations.calendarEvents.decode({}).limit, 50);
      expect(
        NodeOperations.remindersList.decode({}).filter,
        ReminderFilter.incomplete,
      );
      expect(NodeOperations.motionActivity.decode({}).isGiven, isFalse);
    });

    test('that contradict each other are refused', () {
      expect(
        () => NodeOperations.motionPedometer.decode({
          'startISO': '2026-01-02T00:00:00Z',
          'endISO': '2026-01-01T00:00:00Z',
        }),
        failsWith('INVALID_REQUEST'),
      );
      expect(
        () => NodeOperations.calendarAdd.decode({
          'title': 'x',
          'startISO': '2026-01-02T00:00:00Z',
          'endISO': '2026-01-02T00:00:00Z',
        }),
        failsWith('CALENDAR_INVALID'),
      );
    });

    test('that are missing are refused', () {
      expect(
        () => NodeOperations.contactsAdd.decode({'phoneNumbers': <Object>[]}),
        failsWith('CONTACTS_INVALID'),
      );
      expect(
        () => NodeOperations.remindersAdd.decode({'title': ' '}),
        failsWith('REMINDERS_INVALID'),
      );
      expect(
        () => NodeOperations.smsSend.decode({'to': '1'}),
        failsWith('INVALID_REQUEST'),
      );
      expect(
        () => NodeOperations.systemNotify.decode({'title': ''}),
        failsWith('INVALID_REQUEST'),
      );
      expect(
        () => NodeOperations.systemRun.decode({
          'command': ['ls', 1],
        }),
        failsWith('INVALID_REQUEST'),
      );
      expect(
        () => NodeOperations.notificationsActions.decode({
          'key': 'k',
          'action': 'reply',
        }),
        failsWith('INVALID_REQUEST'),
      );
    });

    test('a time without zone is local', () {
      final event = NodeOperations.calendarAdd.decode(
        {
          'title': 'x',
          'startISO': '2026-01-02T10:00:00+02:00',
          'endISO': '2026-01-02T10:00:00',
        }..['endISO'] = '2026-01-03T10:00:00',
      );
      expect(event.start, DateTime.utc(2026, 1, 2, 8));
      expect(event.end, DateTime(2026, 1, 3, 10).toUtc());
    });
  });

  group('results', () {
    test('leave out what is not known', () {
      expect(
        NodeOperations.locationGet.encode(
          LocationFix(
            latitude: 1.5,
            longitude: 2,
            accuracyMeters: 10,
            time: DateTime.utc(2026),
            isPrecise: true,
          ),
        ),
        {
          'lat': 1.5,
          'lon': 2.0,
          'accuracyMeters': 10.0,
          'timestamp': '2026-01-01T00:00:00.000Z',
          'isPrecise': true,
        },
      );
    });

    test('of device.status', () {
      final json = NodeOperations.deviceStatus.encode(
        const DeviceStatus(
          batteryLevel: 0.424,
          batteryState: BatteryState.charging,
          isLowPowerMode: false,
          thermalState: ThermalState.nominal,
          storageTotalBytes: 100,
          storageFreeBytes: 40,
          isOnline: true,
          interfaces: [NetworkInterface.wifi],
          uptime: Duration(milliseconds: 1500),
        ),
      )!;
      expect(json['battery'], {
        'level': 0.424,
        'levelPercent': 42,
        'state': 'charging',
        'lowPowerModeEnabled': false,
      });
      expect(json['storage'], {
        'totalBytes': 100,
        'freeBytes': 40,
        'usedBytes': 60,
      });
      expect(json['uptimeSeconds'], 1.5);
    });

    test('of system.run always name the error', () {
      expect(
        NodeOperations.systemRun.encode(
          const RunResult(stdout: 'a', stderr: '', exitCode: 0),
        ),
        {
          'exitCode': 0,
          'timedOut': false,
          'success': true,
          'stdout': 'a',
          'stderr': '',
          'error': null,
        },
      );
    });

    test('of system.notify are empty', () {
      expect(NodeOperations.systemNotify.encode(null), isNull);
    });

    test('of notifications.list are cut', () {
      final json = NodeOperations.notificationsList.encode(
        PostedNotifications([
          (
            key: 'k',
            packageName: 'p',
            postedAt: DateTime.utc(2026),
            isOngoing: false,
            isClearable: true,
            title: 't',
            text: 'x' * 1000,
            subText: null,
            category: null,
            channelId: null,
          ),
        ]),
      )!;
      final shown = (json['notifications']! as List).single as Map;
      expect(shown['text'], hasLength(512));
      expect(shown.containsKey('subText'), isFalse);
    });
  });
}
