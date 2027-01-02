import 'dart:async';
import 'dart:convert';

import 'package:fc_channels/src/adapter/channel_adapter.dart';
import 'package:fc_channels/src/adapter/channel_event.dart';
import 'package:fc_channels/src/signal/signal_adapter.dart';
import 'package:fc_channels/src/signal/signal_channel.dart';
import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';
import 'package:test/test.dart';

import '../telegram/fake_telegram.dart' show FakeLink, until;
import 'fake_signal.dart';

void main() {
  late FakeSignal server;
  late FakeLink link;

  setUp(() async {
    server = await FakeSignal.start();
    link = FakeLink();
  });
  tearDown(() => server.close());

  SignalAdapter open() => const SignalChannel().open(signalSetup(server.url));

  ({Future<void> done, CancelToken cancel}) start([SignalAdapter? adapter]) {
    final cancel = CancelToken();
    final done = (adapter ?? open()).run(link, cancel);
    done.ignore();
    addTearDown(() {
      cancel.cancel();
      return done.catchError((Object _) {});
    });
    return (done: done, cancel: cancel);
  }

  Future<List<MessageReceived>> receive(List<JsonMap> reports) async {
    reports.forEach(server.push);
    await open().sync(link, CancelToken());
    return link.events.cast<MessageReceived>();
  }

  Matcher problem({
    required bool needsOwner,
    String words = '',
    Object? fault,
  }) => isA<ChannelProblem>()
      .having((p) => p.needsOwner, 'needsOwner', needsOwner)
      .having((p) => p.message, 'message', contains(words))
      .having((p) => p.fault, 'fault', fault ?? anything);

  group('setup', () {
    Future<Object?> verify(String url, {String number = ownNumber}) =>
        const SignalChannel()
            .verify(signalSetup(url, number: number), CancelToken())
            .then<Object?>((a) => a.id, onError: (Object e) => e);

    test('accepts a number with spaces that the server has', () async {
      expect(await verify(server.url, number: '+34 600-000-000'), ownNumber);
    });

    test('knows both ways servers list their accounts', () async {
      server.accounts = [
        {'number': '+4900000000', 'aci': friendUuid},
        {'number': ownNumber, 'aci': ownUuid},
      ];
      expect(await verify(server.url), ownNumber);
      server.accounts = [
        {'number': '', 'aci': ownUuid},
      ];
      expect(
        await verify(server.url),
        problem(
          needsOwner: true,
          words: 'no account',
          fault: ChannelFault.accountMissing,
        ),
      );
    });

    test('says what is wrong', () async {
      expect(
        await verify('not a url'),
        problem(
          needsOwner: true,
          words: 'address',
          fault: ChannelFault.malformed,
        ),
      );
      expect(
        await verify(server.url, number: '600000000'),
        problem(
          needsOwner: true,
          words: 'country code',
          fault: ChannelFault.malformed,
        ),
      );
      expect(
        await verify(server.url, number: '+4912345678'),
        problem(
          needsOwner: true,
          words: 'no account',
          fault: ChannelFault.accountMissing,
        ),
      );
      server.answer('/v1/about', 200, {'hello': 'world'});
      expect(
        await verify(server.url),
        problem(
          needsOwner: true,
          words: 'no signal-cli-rest-api',
          fault: ChannelFault.addressWrong,
        ),
      );
      server.answer('/v1/about', 401);
      expect(
        await verify(server.url),
        problem(
          needsOwner: true,
          words: 'sign-in',
          fault: ChannelFault.signInRefused,
        ),
      );
      server.answer('/v1/about', 502);
      expect(await verify(server.url), problem(needsOwner: false));
    });

    test('signs in to a proxy, also for the WebSocket', () async {
      server.mode = 'json-rpc';
      final adapter = const SignalChannel().open(
        signalSetup(server.url, login: 'me:p@ss word'),
      );
      start(adapter);
      await link.isConnected;
      await until(() => server.sockets.isNotEmpty);
      expect(
        server.requests.map((r) => r.authorization),
        everyElement('Basic ${base64.encode(utf8.encode('me:p@ss word'))}'),
      );
      expect(server.requests, hasLength(3));
    });

    test('keeps passwords out of the address', () async {
      expect(
        await verify(server.url.replaceFirst('//', '//me:secret@')),
        problem(
          needsOwner: true,
          words: 'Proxy sign-in',
          fault: ChannelFault.malformed,
        ),
      );
      expect(server.requests, isEmpty);
    });

    test('an unreachable server is worth another try', () async {
      final url = server.url;
      await server.close();
      expect(
        await verify(url),
        problem(needsOwner: false, words: 'not reachable'),
      );
      server = await FakeSignal.start();
    });
  });

  group('receiving', () {
    test('a direct message', () async {
      final events = await receive([incoming('hi')]);
      final event = events.single;
      expect(event.id, '$friendUuid:1800000000000');
      expect(event.messageId, '1800000000000:$friendUuid');
      expect(event.chat.id, friendUuid);
      expect(event.chat.kind, ChatKind.direct);
      expect(event.sender.name, 'Ana');
      expect(event.sender.aliases, {friend});
      expect(event.isForUs, isTrue);
      expect(event.at, DateTime.utc(2027, 1, 15, 8));
      // Version 1 went by the number.
      expect(event.chat.formerly.single.id, friend);
    });

    test('a chat had no other name without a number, or as a group', () async {
      final events = await receive([
        envelope(
          source: friendUuid,
          data: {'timestamp': 1, 'message': 'hi'},
          extra: {'sourceNumber': null},
        ),
        incoming('hi all', timestamp: 2, group: 'team'),
      ]);
      expect(events.map((event) => event.chat.formerly), [isEmpty, isEmpty]);
    });

    test('what is not a message is left out', () async {
      final events = await receive([
        envelope(extra: {'receiptMessage': <String, Object?>{}}),
        envelope(extra: {'typingMessage': <String, Object?>{}}),
        incoming(
          '',
          extra: {
            'reaction': <String, Object?>{'emoji': '👍'},
          },
        ),
        incoming('', extra: {'remoteDelete': <String, Object?>{}}),
        incoming(''),
        // Of another number of the same server.
        {...incoming('not ours'), 'account': '+4900000000'},
        {'error': 'something'},
      ]);
      expect(events, isEmpty);
    });

    test('one that cannot be read does not take others with it', () async {
      final events = await receive([
        incoming('before'),
        incoming('from the far future', timestamp: 0x7fffffffffffffff),
        incoming('after', timestamp: 2),
      ]);
      expect(events.map((e) => e.text), ['before', 'after']);

      server.mode = 'json-rpc';
      start();
      await until(() => server.sockets.isNotEmpty);
      server
        ..push(incoming('x', timestamp: 0x7fffffffffffffff))
        ..push(incoming('live', timestamp: 3));
      await link.stored(3);
      expect((link.events.last as MessageReceived).text, 'live');
    });

    test('group mentions are found and taken out', () async {
      final events = await receive([
        incoming(
          '\ufffc, ask \ufffc 👍',
          group: 'aGk=',
          extra: {
            'mentions': [
              {'start': 0, 'length': 1, 'number': ownNumber, 'uuid': ownUuid},
              {'start': 7, 'length': 1, 'name': 'Bo', 'uuid': 'bo'},
            ],
          },
        ),
        incoming('no one in particular', group: 'aGk=', timestamp: 2),
        incoming('/new', group: 'aGk=', timestamp: 3),
      ]);
      expect(events[0].text, 'ask @Bo 👍');
      expect(events.map((e) => e.isForUs), [true, false, true]);
      expect(events[0].chat.kind, ChatKind.group);
      expect(events[0].chat.title, 'Team');
      expect(events[0].chat.id, 'group.${base64.encode(utf8.encode('aGk='))}');
      // Learned from the mention, for quotes and later mentions.
      expect(link.memory['uuid.$ownNumber'], ownUuid);
    });

    test('a note to self is a message, what goes to others is not', () async {
      final events = await receive([
        sentElsewhere('remind me'),
        sentElsewhere('to a friend', to: friend, toUuid: friendUuid),
      ]);
      expect(events.single.text, 'remind me');
      expect(events.single.chat.id, ownUuid);
      expect(events.single.isForUs, isTrue);
    });

    test('the agent does not read its own note to self back', () async {
      final adapter = open();
      final sent = await adapter.send(
        const OutgoingMessage(
          target: DeliveryTarget(channel: 'signal', chatId: ownUuid),
          text: 'done',
        ),
        cancel: CancelToken(),
      );
      final timestamp = int.parse((sent as SendSucceeded).externalIds.single);
      server.push(sentElsewhere('done', timestamp: timestamp));
      await adapter.sync(link, CancelToken());
      expect(link.events, isEmpty);
    });

    test('a quote of what the agent said addresses it', () async {
      final adapter = open();
      const team = DeliveryTarget(channel: 'signal', chatId: 'group.YUdrPQ==');
      final sent = await adapter.send(
        const OutgoingMessage(target: team, text: 'the answer'),
        cancel: CancelToken(),
      );
      server.push(
        incoming(
          'why?',
          group: 'aGk=',
          extra: {
            'quote': {
              'id': int.parse((sent as SendSucceeded).externalIds.single),
              'author': ownNumber,
              'authorNumber': ownNumber,
              'text': 'the answer',
            },
          },
        ),
      );
      await adapter.sync(link, CancelToken());
      final event = link.events.single as MessageReceived;
      expect(event.isForUs, isTrue);
      expect(event.quoted!.isOurs, isTrue);
      expect(event.quoted!.text, 'the answer');
    });

    test('a reaction counts on what the agent said', () async {
      JsonMap reaction({String author = ownNumber, bool isRemove = false}) => {
        'reaction': <String, Object?>{
          'emoji': '👍',
          'targetAuthor': author,
          'targetAuthorNumber': author,
          'targetSentTimestamp': 1800000000123,
          'isRemove': isRemove,
        },
      };
      server
        ..push(incoming('', extra: reaction(author: '+34699999999')))
        ..push(incoming('', extra: reaction(isRemove: true)))
        ..push(incoming('', extra: reaction()))
        ..push(incoming('', group: 'aGk=', extra: reaction()));
      await open().sync(link, CancelToken());
      final [direct as ReactionGiven, inGroup as ReactionGiven] = link.events;
      expect(direct.emoji, '👍');
      expect(direct.messageId, '1800000000123');
      expect(direct.chat.kind, ChatKind.direct);
      expect(inGroup.chat.id, 'group.YUdrPQ==');
      expect(inGroup.sender.id, direct.sender.id);
    });

    test('attachments are fetched only when opened', () async {
      server.attachments['abc.ogg'] = [1, 2, 3];
      final events = await receive([
        incoming(
          '',
          extra: {
            'attachments': [
              {'id': 'abc.ogg', 'contentType': 'audio/ogg', 'size': 3},
              {'id': 'gone', 'contentType': 'image/png', 'filename': 'p.png'},
            ],
          },
        ),
      ]);
      final [voice, photo] = events.single.files;
      expect(
        (voice.name, voice.isVoiceNote, voice.bytes),
        ('attachment.ogg', true, 3),
      );
      expect((photo.name, photo.isVoiceNote), ('p.png', false));
      expect(server.of('/v1/attachments'), isEmpty);
      final content = await voice.open(CancelToken()).toList();
      expect(content.expand((c) => c), [1, 2, 3]);
      await expectLater(
        photo.open(CancelToken()).drain<void>(),
        throwsA(isA<Exception>()),
      );
    });

    test('a reply has the files of the message it answers', () async {
      server.attachments['a.jpg'] = [1, 2, 3];
      JsonMap reply(int timestamp, {required String author, String? group}) =>
          incoming(
            'What is this?',
            timestamp: timestamp,
            group: group,
            extra: {
              'quote': {
                'id': 1000,
                'author': author,
                'authorUuid': author,
                'text': '',
                'attachments': [
                  {'contentType': 'image/jpeg', 'filename': 'plant.jpg'},
                ],
              },
            },
          );
      final events = await receive([
        incoming(
          '',
          timestamp: 1000,
          extra: {
            'attachments': [
              {'id': 'a.jpg', 'contentType': 'image/jpeg', 'size': 3},
            ],
          },
        ),
        reply(1001, author: friendUuid),
        // Whoever quotes chooses the time, and this is another chat.
        reply(1002, author: friendUuid, group: 'aGk='),
        reply(1003, author: '11111111-2222-3333-4444-555555555555'),
      ]);
      final quoted = [for (final event in events.skip(1)) event.quoted!];
      final [here, elsewhere, other] = quoted;
      expect(
        (await here.files.single.open(CancelToken()).toList()).expand((c) => c),
        [1, 2, 3],
      );
      expect(here.isBySender, isTrue);
      expect(elsewhere.files.single.name, 'plant.jpg');
      await expectLater(
        elsewhere.files.single.open(CancelToken()).drain<void>(),
        throwsA(isA<Exception>()),
      );
      expect(other.isBySender, isFalse);
    });

    test('view-once content is not opened', () async {
      final events = await receive([
        incoming(
          '',
          extra: {
            'viewOnce': true,
            'attachments': [
              {'id': 'x', 'contentType': 'image/png'},
            ],
          },
        ),
      ]);
      expect(events.single.files, isEmpty);
      expect(events.single.text, '[View-once message]');
    });
  });
}
