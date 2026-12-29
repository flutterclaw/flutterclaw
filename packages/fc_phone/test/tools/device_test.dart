import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_llm/fc_llm.dart' show BlobRef;
import 'package:fc_phone/fc_phone.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import 'support/harness.dart';

/// A directory next to the workspace that nothing may reach.
Directory _outside() {
  final directory = Directory.systemTemp.createTempSync('outside_');
  addTearDown(() => directory.deleteSync(recursive: true));
  File('${directory.path}/secret.txt').writeAsStringSync('secret');
  return directory;
}

void main() {
  group('camera', () {
    test('puts the picture in the workspace and shows it', () async {
      final h = Harness();

      final result = await h.call('camera', {'action': 'take'});

      final file = objects((jsonDecode(result.text) as Map)['files']).single;
      expect(file['path'], 'photos/photo-20270104-100000.jpg');
      final picture = result.media.single;
      expect(picture.mimeType, 'image/jpeg');
      final bytes = File(picture.blob.path).readAsBytesSync();
      expect(picture.blob.sha256, sha256.convert(bytes).toString());
      expect(picture.blob.bytes, bytes.length);
      expect(h.phone.leftovers, isEmpty);
    });

    test(
      'keeps pictures in the store of the runtime when there is one',
      () async {
        final h = Harness();
        final store = _Store();
        final tools = PhoneTools(
          h.phone,
          tools: deviceTools(),
          media: () => store,
        );
        addTearDown(tools.close);

        final result = await tools.run(
          HostToolCall(
            name: 'camera',
            arguments: const {'action': 'photos'},
            context: ToolContext(
              agentId: 'main',
              principal: Principal.owner,
              workspace: h.workspace.path,
              cancel: CancelToken(),
            ),
          ),
        );

        expect(store.names, ['beach.jpg']);
        expect(result.media.single.blob.path, '/store/beach.jpg');
      },
    );

    test('tells the user which agent takes a snap', () async {
      final h = Harness();

      await h.ok('camera', {'action': 'snap', 'side': 'front'});

      final snap = h.phone.calls.last;
      expect(snap.arguments, containsPair('askedBy', 'Ada'));
      expect(snap.arguments, containsPair('side', CameraSide.front));
    });

    test('says when the user took or chose nothing', () async {
      final h = Harness();
      h.phone.camera
        ..userTakes = false
        ..userScans = null;
      h.phone.photos.userPicks = [];

      for (final action in ['take', 'scan', 'pick']) {
        final result = await h.call('camera', {'action': action});
        expect(result.isError, isFalse);
        expect(result.text, contains('closed'), reason: action);
      }
    });

    test('a second picture of one name does not replace the first', () async {
      final h = Harness();

      final first = await h.ok('camera', {'action': 'photos'});
      h.phone.setPermission(PhoneAbility.photos, PermissionState.limited);
      final again = await h.ok('camera', {'action': 'photos'});
      expect(first['note'], isNot(contains('only some photos')));
      expect(again['note'], contains('only some photos'));

      expect(objects(again['files']).single['path'], 'photos/beach-2.jpg');
    });

    test('does not follow a folder that leads outside', () async {
      final h = Harness();
      final outside = _outside();
      Link('${h.workspace.path}/photos').createSync(outside.path);

      final message = await h.refused('camera', {'action': 'photos'});

      expect(message, contains('not a folder of the workspace'));
      expect(outside.listSync(), hasLength(1));
      expect(h.phone.leftovers, isEmpty);
    });

    test('cuts a code that goes on and on', () async {
      final h = Harness();
      h.phone.camera.userScans = ScannedCode('a' * 10000);

      final data = await h.ok('camera', {'action': 'scan'});

      expect((data['text']! as String).length, lessThan(4100));
    });
  });

  group('files from the user', () {
    test('keeps their names, made harmless', () async {
      final h = Harness();
      h.phone.doors.userFiles = {
        '../../evil.sh': utf8.encode('a'),
        '.hidden': utf8.encode('b'),
        'r\u202egnp.exe': utf8.encode('c'),
        '${'名' * 200}.txt': utf8.encode('d'),
      };

      final data = await h.ok('files_from_user', {});

      final paths = objects(data['files']).map((f) => f['path']! as String);
      expect(paths.take(3), [
        'inbox/evil.sh',
        'inbox/hidden',
        'inbox/rgnp.exe',
      ]);
      expect(paths.last, startsWith('inbox/名'));
      expect(paths.last, endsWith('.txt'));
      for (final path in paths) {
        expect(File('${h.workspace.path}/$path').existsSync(), isTrue);
      }
      expect(h.phone.leftovers, isEmpty);
    });

    test('refuses a bad folder before asking the user', () async {
      final h = Harness();
      final outside = _outside();
      Link('${h.workspace.path}/out').createSync(outside.path);

      for (final folder in ['..', '../x', '/tmp', 'out', 'out/sub', '.git']) {
        await h.refused('files_from_user', {'folder': folder});
      }

      expect(h.phone.called, isEmpty);
      expect(outside.listSync(), hasLength(1));
    });

    test('takes at most twenty and says how many are left', () async {
      final h = Harness();
      h.phone.doors.userFiles = {
        for (var i = 0; i < 23; i++) 'f$i.txt': utf8.encode('x'),
      };

      final data = await h.ok('files_from_user', {});

      expect(data['files'], hasLength(20));
      expect(data['left_out'], 3);
      expect(h.phone.leftovers, isEmpty);
    });
  });

  group('share', () {
    test('shares only files of the workspace', () async {
      final h = Harness();
      final outside = _outside();
      h.write('ok.txt', 'mine');
      Link('${h.workspace.path}/link.txt')
          .createSync('${outside.path}/secret.txt');

      for (final path in [
        '${outside.path}/secret.txt',
        '../${outside.uri.pathSegments.reversed.skip(1).first}/secret.txt',
        'link.txt',
        'missing.txt',
        '.',
      ]) {
        await h.refused('share', {
          'paths': [path],
        });
      }
      final result = await h.call('share', {
        'paths': ['ok.txt'],
      });

      expect(result.isError, isFalse);
      expect(h.phone.doors.shared.single.contents, ['mine']);
    });

    test('gives apps that have one a subject', () async {
      final h = Harness();
      const call = {'text': 'hello', 'subject': 'Greetings'};
      await h.call('share', call);
      expect(h.phone.doors.shared.single.subject, 'Greetings');
      expect((await h.card('share', call)).action, contains('Greetings'));
    });

    test('says when the user shared nothing', () async {
      final h = Harness();
      h.phone.doors.userShares = false;

      final result = await h.call('share', {'text': 'hello'});

      expect(result.text, contains('Nothing was shared'));
    });
  });

  group('open', () {
    test('refuses addresses that can do harm', () async {
      final h = Harness();

      for (final target in [
        'file:///data/data/app/secrets',
        'CONTENT://contacts/1',
        'javascript:alert(1)',
        'intent://x#Intent;end',
        'data:text/html,hi',
        'tel:*21*123#',
        'mailto:a@example.org',
        'telprompt:123',
        'facetime://vera@example.org',
        'shortcuts://run-shortcut?name=x',
        'flutterclaw://pair',
        'oc-pair://abc',
        'https://bank.example@evil.example/',
        'https://',
        'not an address',
        'https://exa\u200bmple.org',
      ]) {
        await h.refused('open', {'action': 'url', 'target': target});
      }

      expect(h.phone.doors.opened, isEmpty);
    });

    test('opens web addresses and app links', () async {
      final h = Harness();

      await h.ok('open', {'action': 'url', 'target': 'example.org/a?b=1'});
      await h.ok('open', {'action': 'url', 'target': 'example.org:8080/a'});
      await h.ok('open', {'action': 'url', 'target': 'spotify:album:1'});

      expect(h.phone.doors.opened.map((u) => '$u'), [
        'https://example.org/a?b=1',
        'https://example.org:8080/a',
        'spotify:album:1',
      ]);
    });

    test('asks which app when several match', () async {
      final h = Harness();
      h.phone.apps.installed.add(const PhoneApp(id: 'x', name: 'Music\nMaker'));

      await h.ok('open', {'action': 'app', 'target': 'music'});
      final message = await h.refused('open', {
        'action': 'app',
        'target': 'mu',
      });

      expect(h.phone.apps.opened, ['com.example.music']);
      expect(message, contains('Music, Music Maker'));
    });

    test('offers no apps where only the screen tool can open them', () async {
      final h = Harness();
      h.phone.apps.opensAlone = false;

      await h.refused('open', {'action': 'app', 'target': 'music'});

      expect(h.phone.apps.opened, isEmpty);
    });

    test('shows a place in the map of each system', () async {
      for (final (isAndroid, start) in [
        (true, 'geo:0,0?q='),
        (false, 'https://maps.apple.com/?q='),
      ]) {
        final h = Harness(isAndroid: isAndroid);

        await h.ok('open', {'action': 'map', 'target': 'Café & Bar'});

        expect(
          '${h.phone.doors.opened.single}',
          '${start}Caf%C3%A9%20%26%20Bar',
        );
      }
    });
  });

  group('compose', () {
    test('never dials codes and checks addresses', () async {
      final h = Harness();

      for (final arguments in <Map<String, Object?>>[
        {'action': 'call', 'to': '*21*0301234#'},
        {'action': 'call', 'to': '#31#'},
        {
          'action': 'call',
          'to': ['12', '34'],
        },
        {'action': 'text', 'to': 'mum'},
        {'action': 'email', 'to': 'a@b.c, d@e.f'},
        {'action': 'email', 'to': []},
      ]) {
        await h.refused('compose', arguments);
      }

      expect(h.phone.called, isEmpty);
    });

    test('opens the app filled in and says who sends', () async {
      final h = Harness();

      final result = await h.call('compose', {
        'action': 'email',
        'to': ['v@example.org'],
        'subject': 'Hi',
        'body': 'Text',
      });

      expect(result.text, contains('The user sends it'));
      expect(h.phone.messages.emails.single.subject, 'Hi');
    });
  });

  group('alarm', () {
    test('rings on weekdays at a time', () async {
      final h = Harness(isAndroid: false);

      final data = await h.ok('alarm', {
        'action': 'set',
        'time': '7:05',
        'weekdays': ['Monday', 'fri'],
      });

      expect((data['set']! as Map)['weekdays'], ['mon', 'fri']);
      expect((data['set']! as Map)['time'], '07:05');
    });

    test('says that Android keeps it', () async {
      final h = Harness();

      final result = await h.call('alarm', {
        'action': 'timer',
        'duration_seconds': 90,
      });

      expect(result.text, contains('cannot be listed'));
      expect(
        await h.refused('alarm', {'action': 'list'}),
        contains('set, timer'),
      );
    });

    test('refuses times that cannot ring', () async {
      final h = Harness();

      for (final arguments in <Map<String, Object?>>[
        {'action': 'set'},
        {'action': 'set', 'time': '25:00'},
        {'action': 'set', 'time': '07:00', 'at': '2027-01-05T07:00'},
        {'action': 'set', 'at': '2027-01-01T07:00'},
        {'action': 'set', 'at': '2027-01-05'},
        {'action': 'set', 'at': '2029-01-05T07:00'},
        {
          'action': 'set',
          'time': '07:00',
          'weekdays': ['noday'],
        },
        {'action': 'timer', 'duration_seconds': 0},
      ]) {
        await h.refused('alarm', arguments);
      }
      expect(h.phone.called, isEmpty);
    });
  });

  test('cancels the alarm that was named, whoever set it', () async {
    final h = Harness(isAndroid: false);
    final set = await h.phone.clock.set(at: h.at(2, 1, 7), label: 'Wake up');
    final wrong = {'action': 'cancel', 'id': set!.id, 'label': 'Tea'};
    expect(await h.refused('alarm', wrong), contains('"Wake up"'));
    expect(
      await h.refused('alarm', {...wrong, 'id': 'x'}),
      contains('no alarm'),
    );
    expect(h.phone.clock.all, hasLength(1));
    await h.call('alarm', {...wrong, 'label': 'wake up'});
    expect(h.phone.clock.all, isEmpty);
    // Labels can be from agents of other machines.
    expect(h.tool('alarm')!.descriptor.hasUntrustedOutput, isTrue);
  });

  group('the rest', () {
    test('notifications are filtered by app and answered', () async {
      final h = Harness();
      h.phone.notifications.add('Mail', title: 'A');
      final chat = h.phone.notifications.add(
        'Chat',
        title: 'Vera',
        text: 'b' * 900,
        canReply: true,
      );

      final data = await h.ok('notifications', {
        'action': 'list',
        'app': 'chat',
      });
      await h.call('notifications', {
        'action': 'reply',
        'key': chat.key,
        'title': 'Vera',
        'text': 'Yes',
      });
      for (final (title, text) in [
        ('Bank', 'No'),
        (null, 'No'),
        // The card would leave out something in the middle.
        ('Vera', 'x' * 2001),
      ]) {
        await h.refused('notifications', {
          'action': 'reply',
          'key': chat.key,
          'title': ?title,
          'text': text,
        });
      }

      final notice = objects(data['notifications']).single;
      expect(notice['can_reply'], isTrue);
      expect((notice['text']! as String).length, lessThan(560));
      expect(h.phone.notifications.replies.single.text, 'Yes');
    });

    test('volume is in percent', () async {
      final h = Harness();

      final set = await h.ok('media', {'action': 'volume', 'level': 30});
      h.phone.player.level = null;

      expect(set['level'], 30);
      expect(
        await h.refused('media', {'action': 'volume'}),
        contains('volume'),
      );
    });

    test('plays only what it may', () async {
      final h = Harness();
      final outside = _outside();

      await h.refused('media', {
        'action': 'play',
        'path': '${outside.path}/secret.txt',
      });
      for (final url in [
        'file:///etc/passwd',
        'content://x',
        'http:x',
        'http://127.0.0.1:18789/a.mp3',
        'http://192.168.1.1/restart',
        'https://router.home.example/restart',
      ]) {
        await h.refused('media', {'action': 'play_url', 'url': url});
      }

      expect(h.phone.player.played, isEmpty);
    });

    test('the player gets the address where the sound is in the end', () async {
      final h = Harness(
        findSound: (address) => Uri.parse('https://cdn.example/a.mp3'),
      );
      await h.call('media', {
        'action': 'play_url',
        'url': 'https://radio.example/listen',
      });
      expect(
        h.phone.player.played.single.source,
        Uri.parse('https://cdn.example/a.mp3'),
      );
    });

    test('speaking stops when the call is cancelled', () async {
      final h = Harness();
      h.phone.hold('player.speak');
      final cancel = CancelToken();

      final speaking = h.call('media', {
        'action': 'speak',
        'text': 'A long story',
      }, cancel: cancel);
      final outcome = expectLater(speaking, throwsA(isA<CancelledException>()));
      await Future<void>.delayed(Duration.zero);
      cancel.cancel();

      await outcome;
      expect(h.phone.player.spoken, isEmpty);
    });

    test('an approximate location says so', () async {
      final h = Harness();
      h.phone.setPermission(PhoneAbility.location, PermissionState.limited);

      final data = await h.ok('location', {});

      expect(data['approximate'], isTrue);
      expect(h.phone.calls.last.arguments, containsPair('isPrecise', false));
      expect(data['measured_at'], '2027-01-04T10:00:00+01:00');
    });

    test('activity has steps and minutes', () async {
      final h = Harness();
      h.phone.motion
        ..counted.add((at: h.at(1, 4, 8), count: 1200))
        ..spans.add(
          MotionSpan(
            Period(h.at(1, 4, 8), h.at(1, 4, 8, 20)),
            MotionKind.walking,
          ),
        );

      final data = await h.ok('activity', {});

      expect(data['steps'], 1200);
      expect(data['minutes'], {'walking': 20});
      expect(data['from'], '2027-01-04T00:00:00+01:00');
      await h.refused('activity', {'start': '2027-02-01'});
      await h.refused('activity', {'start': '2026-11-01'});
    });

    test('a phone that only counts steps still tells them', () async {
      final h = Harness();
      h.phone.motion.counted.add((at: h.at(1, 4, 8), count: 1200));
      h.phone.fail(
        'motion.activities',
        const PhoneUnavailable(Obstacle.unsupported, 'No history.'),
      );

      final data = await h.ok('activity', {});

      expect(data['steps'], 1200);
      expect(data, isNot(contains('minutes')));
      expect(data['activities_note'], contains('does not record'));
    });

    test('status reads like a person would say it', () async {
      final h = Harness();

      final data = await h.ok('phone_status', {});

      expect(data['battery_percent'], 80);
      expect(data['storage'], '59.6 GB free of 119.2 GB');
      expect(data['system'], 'Android 16');
      expect(data['local_time'], '2027-01-04T10:00:00+01:00');
    });

    test('a long clipboard is cut and an empty one said', () async {
      final h = Harness();
      h.phone.clipboard.content = 'x' * 50000;

      final long = await h.ok('clipboard', {'action': 'read'});
      h.phone.clipboard.content = null;
      final empty = await h.ok('clipboard', {'action': 'read'});

      expect((long['text']! as String).length, lessThan(20100));
      expect(empty['note'], contains('no text'));
    });

    test('a shortcut gets its input and gives its answer', () async {
      final h = Harness(isAndroid: false);
      h.phone.shortcuts.made['Echo'] = (input) => 'got $input';

      final data = await h.ok('run_shortcut', {'name': 'Echo', 'input': 'hi'});
      final missing = await h.refused('run_shortcut', {'name': 'Nope'});

      expect(data['output'], 'got hi');
      expect(missing, contains('Nope'));
    });

    test('notify shows what the agent wants the user to know', () async {
      final h = Harness();

      final result = await h.tools.run(
        HostToolCall(
          name: 'notify',
          arguments: const {
            'title': 'The flight is late',
            'message': 'It leaves at 18:40.',
          },
          context: ToolContext(
            agentId: 'main',
            sessionId: 's1',
            principal: Principal.owner,
            workspace: h.workspace.path,
            cancel: CancelToken(),
          ),
        ),
      );

      expect(result.isError, isFalse, reason: result.text);
      expect(h.phone.doors.notices.single, (
        askedBy: 'Ada',
        title: 'The flight is late',
        body: 'It leaves at 18:40.',
      ));
      // A tap opens the conversation of the turn.
      expect(h.phone.doors.subjects.single, (agentId: 'main', sessionId: 's1'));
      expect(h.tool('notify')!.isOwnerOnly, isTrue);
    });

    test('the torch goes on and off', () async {
      final h = Harness();

      await h.call('signal', {'action': 'torch_on'});
      final on = h.phone.doors.isTorchOn;
      await h.call('signal', {'action': 'torch_off'});

      expect(on, isTrue);
      expect(h.phone.doors.isTorchOn, isFalse);
    });
  });
}

final class _Store implements MediaService {
  final List<String> names = [];

  @override
  Future<Attachment> import(
    Stream<List<int>> bytes, {
    required String name,
    required String mimeType,
  }) async {
    await bytes.drain<void>();
    names.add(name);
    return Attachment(
      id: name,
      name: name,
      mimeType: mimeType,
      blob: BlobRef(path: '/store/$name', sha256: 'x', bytes: 1),
    );
  }

  @override
  Attachment? attachment(String id) => null;

  @override
  Stream<List<int>> open(BlobRef blob) => const Stream.empty();
}
