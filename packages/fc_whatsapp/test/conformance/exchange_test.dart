import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_whatsapp/src/api/linking.dart';
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';
import 'package:test/test.dart';

import '../support/world.dart';
import 'outline.dart';

// What our client sends next to what the client of upstream sent in the same
// situations, which `upstream/record.dart` wrote down. Each test names what is
// different on purpose.
void main() {
  final recorded = [
    for (final MapEntry(:key, :value) in _read('exchange.json').entries)
      MapEntry(key, [for (final stanza in value as List) _Stanza(stanza)]),
  ];
  final theirs = Map.fromEntries(recorded);
  final ours = <String, List<_Stanza>>{};

  setUpAll(() async => ours.addAll(await _replay()));

  /// Compares the stanzas with [tags] of a scene, in any order.
  void same(
    String scene, {
    Set<String> tags = const {'message', 'receipt', 'ack', 'chatstate'},
    String Function(String line)? change,
  }) {
    Iterable<String> texts(Map<String, List<_Stanza>> of) => of[scene]!
        .where((stanza) => tags.contains(stanza.tag))
        .map((stanza) => stanza.text);
    expect(
      texts(ours).map((text) => change?.call(text) ?? text),
      unorderedEquals(texts(theirs)),
    );
  }

  /// Our questions with these words are the same as those of upstream.
  void asksTheSame(String scene, String words) {
    Set<String> asked(Map<String, List<_Stanza>> of) => {
      for (final stanza in of[scene]!)
        if (stanza.tag == 'iq' && stanza.text.contains(words)) stanza.text,
    };
    expect(asked(ours), isNotEmpty);
    expect(asked(ours), asked(theirs));
  }

  test('linking by code', () => same('link by code', tags: {'iq', 'ack'}));

  test('linking by picture', () => same('link by picture', tags: {'iq'}));

  test('the beginning of a connection', () {
    // Upstream also asks for the servers of files, experiments, blocked people and
    // privacy. We ask when we need to know.
    const later = ['media_conn', 'props', 'xmlns=blocklist', '\n  privacy'];
    final expected = theirs['begin']!
        .map((stanza) => stanza.text)
        .where((text) => !later.any(text.contains));
    expect({...ours['begin']!.map((one) => one.text)}, {...expected});
  });

  for (final scene in [
    'a first message',
    'a message arrives',
    'a second message',
    'a reaction',
    'a picture',
    'by lid',
    'the owner writes on the phone',
    'a message of a group arrives',
    'read',
    'read in a group',
    'typing',
    'news',
    'the key of a group is lost',
    'after that',
  ]) {
    test(scene, () => same(scene));
  }

  test('the name of the owner', () {
    // Upstream leaves out the type here, which can mean that somebody is there.
    String presence(Map<String, List<_Stanza>> of) =>
        of['the owner writes on the phone']!
            .singleWhere((one) => one.tag == 'presence')
            .text;
    expect(presence(theirs), 'presence name=Eva');
    expect(presence(ours), 'presence name=Eva type=unavailable');
  });

  test('to oneself', () {
    // Upstream encrypts the same message twice for the phone, and gives itself a
    // token of trust.
    same(
      'to oneself',
      tags: {'message'},
      change: (text) => text.replaceFirst(
        '    to jid=12025550101@s.whatsapp.net',
        '    to jid=12025550101@s.whatsapp.net x2',
      ),
    );
  });

  for (final scene in [
    'a first file to a group',
    'to a group',
    'a reaction in a group',
  ]) {
    test(scene, () => same(scene, change: _withoutHash));
  }

  test('a message to a group says which devices the sender knows', () {
    // Upstream computes the hash and forgets it. The server says that the device
    // list is old when the hash is there.
    final sent = ours['to a group']!.where((one) => one.tag == 'message');
    expect(sent.single.text, contains(' phash=2:'));
  });

  test('what is sent again', () {
    // Ours has the time of the first attempt too.
    String change(String text) => _withoutHash(text.replaceAll(' t=*', ''));
    same('somebody lost their session', change: change);
    // Upstream proves that it belongs to the account, also to a device that has
    // seen that already.
    same(
      'somebody lost the key of a group',
      change: (text) => change(text).replaceFirst(
        'type=text\n  enc count=1',
        'type=text\n  device-identity […]\n  enc count=1',
      ),
    );
  });

  test('what is asked for again', () {
    // We bring the keys with the first question when there is no session at all,
    // and upstream with the second.
    final asked = [
      for (final side in [ours, theirs])
        side['the session is lost']!
            .where((one) => one.text.contains('type=retry'))
            .last
            .text
            .replaceAll('count=2', 'count=1'),
    ];
    expect(asked.first, asked.last);
  });

  test('questions about people and groups', () {
    asksTheSame('a first message', 'xmlns=usync');
    asksTheSame('a first message', 'xmlns=privacy');
    asksTheSame('a first file to a group', 'xmlns=w:g2');
    asksTheSame('a first file to a group', 'xmlns=usync');
    asksTheSame('a first file to a group', 'xmlns=encrypt');
  });
}

String _withoutHash(String text) =>
    text.replaceAll(RegExp(r' phash=2:[A-Za-z0-9+/]{8}(?= )'), '');

Map<String, Object?> _read(String name) =>
    (jsonDecode(File('test/conformance/$name').readAsStringSync())
            as Map<String, Object?>)['scenes']!
        as Map<String, Object?>;

/// The outline of a stanza.
final class _Stanza {
  _Stanza(Object? lines) : text = (lines! as List).join('\n');

  final String text;

  String get tag => text.split(RegExp(r'[ \n]')).first;
}

/// Does as Eva what upstream did in `upstream/record.dart`.
Future<Map<String, List<_Stanza>>> _replay() async {
  final world = await World.start();
  final World(:server, :eva, :benjamin) = world;
  final clara = server.addAccount('12025550103', name: 'Clara');
  final trip = server.addGroup('Trip', [eva, benjamin, clara]);
  final scenes = <String, List<_Stanza>>{};

  List<_Stanza> heardBy(FakeWaAccount account, {bool ofLinking = false}) {
    final outliner = Outliner();
    final key = '${account.linked.single.noiseKey}';
    return [
      for (final connection in server.connections)
        if ('${connection.noiseKey}' == key &&
            (connection.payload.pairing != null) == ofLinking)
          for (final stanza in connection.heard) _Stanza(outliner.of(stanza)),
    ];
  }

  final linking = world.phone().link(WaLinkByCode(clara.number));
  final shown = await linking.next<WaShowCode>();
  await clara.phone.typeCode(shown.code);
  await linking.end;
  scenes['link by code'] = heardBy(clara, ofLinking: true);
  server.removeDevice(clara.linked.single);

  final me = await world.talker();
  scenes['link by picture'] = heardBy(eva, ofLinking: true);
  await world.passUntil(() => me.phone.leases == 0);
  final device = eva.linked.single;
  await world.until(
    () => device.connection!.heard.any((one) => one.tag == 'presence'),
    reason: 'presence',
  );
  scenes['begin'] = heardBy(eva);
  final ben = await world.talker(benjamin);

  Future<void> scene(
    String name,
    Future<void> Function() body, {
    required bool Function(List<WaNode> stanzas) isOver,
  }) async {
    final heard = device.connection!.heard;
    final before = heard.length;
    await body();
    await world.until(
      () => isOver(heard.skip(before).toList()),
      reason: 'the end of "$name"',
    );
    // Nothing more than that may come.
    await world.time.settle(const Duration(milliseconds: 45));
    final outliner = Outliner();
    scenes[name] = [
      for (final stanza in heard.skip(before)) _Stanza(outliner.of(stanza)),
    ];
  }

  bool Function(List<WaNode>) comes(String tag, int count, [String? type]) =>
      (stanzas) =>
          stanzas
              .where(
                (one) => one.tag == tag && (type ?? one['type']) == one['type'],
              )
              .length >=
          count;

  WaMessageKey keyOf(String text) =>
      me.messages.firstWhere((message) => message.text == text).key;
  Future<void> react(WaMessageKey key) => world.time.run(
    () => me.client.react(key, '\u{1F44D}', cancel: CancelToken.never),
  );
  Future<void> read(List<WaMessageKey> keys) =>
      world.time.run(() => me.client.markRead(keys));

  final to = benjamin.address;
  await scene(
    'a first message',
    () async {
      await me.say(to, 'one');
      await ben.has(1);
    },
    isOver: (all) =>
        comes('ack', 2)(all) && all.any((one) => one.child('tokens') != null),
  );
  await scene('a message arrives', () async {
    await ben.say(eva.address, 'two');
  }, isOver: (all) => comes('receipt', 1)(all) && comes('ack', 1)(all));
  await scene(
    'a second message',
    () => me.say(to, 'three'),
    isOver: comes('ack', 2),
  );
  await scene('a reaction', () => react(keyOf('two')), isOver: comes('ack', 2));
  await scene(
    'a picture',
    () => me.send(
      to,
      WaOutgoing(
        id: newWaMessageId(),
        text: 'a picture',
        file: WaUpload(
          kind: WaFileKind.image,
          mimeType: 'image/jpeg',
          content: fakeBytes(3),
        ),
      ),
    ),
    isOver: comes('ack', 2),
  );
  await scene(
    'to oneself',
    () => me.say(eva.address, 'a note'),
    isOver: comes('ack', 1),
  );
  await scene(
    'by lid',
    () => me.say(benjamin.lidAddress, 'four'),
    isOver: comes('ack', 2),
  );
  await scene('the owner writes on the phone', () async {
    eva.phone.say(to, 'from the phone');
  }, isOver: (all) => comes('receipt', 1)(all) && comes('ack', 1)(all));
  await scene(
    'a first file to a group',
    () => me.send(
      trip.id,
      WaOutgoing(
        id: newWaMessageId(),
        text: '',
        file: WaUpload(
          kind: WaFileKind.voice,
          mimeType: 'audio/ogg; codecs=opus',
          content: fakeBytes(3),
          seconds: 1,
        ),
      ),
    ),
    isOver: comes('ack', 3),
  );
  await scene(
    'to a group',
    () => me.say(trip.id, 'five'),
    isOver: comes('ack', 3),
  );
  await scene('a message of a group arrives', () async {
    await ben.say(trip.id, 'six');
  }, isOver: comes('receipt', 1));
  await scene(
    'a reaction in a group',
    () => react(keyOf('six')),
    isOver: comes('ack', 3),
  );
  await scene('read', () async {
    await ben.say(eva.address, 'seven');
    await world.until(() => me.texts.contains('seven'));
    await read([keyOf('two'), keyOf('seven')]);
  }, isOver: comes('receipt', 2));
  await scene(
    'read in a group',
    () => read([keyOf('six')]),
    isOver: comes('receipt', 1),
  );
  await scene('typing', () async {
    await me.client.showTyping(to.chatId);
    await me.client.showTyping(to.chatId, isRecording: true);
    await me.client.showTyping(benjamin.lidAddress.chatId);
    await me.client.showTyping(trip.id.chatId);
  }, isOver: comes('chatstate', 4));
  await scene('somebody lost their session', () async {
    ben.phone.db.run('DELETE FROM sessions WHERE user = ?', [eva.lid]);
    await me.say(to, 'eight');
    await world.until(() => ben.texts.contains('eight'));
  }, isOver: comes('ack', 1, 'retry'));
  await scene('the session is lost', () async {
    me.phone.db.run('DELETE FROM sessions WHERE user = ?', [benjamin.lid]);
    await ben.say(eva.address, 'nine');
    await world.until(() => me.texts.contains('nine'));
  }, isOver: comes('receipt', 1, 'inactive'));
  await scene('the key of a group is lost', () async {
    me.phone.db.run('DELETE FROM group_keys WHERE user = ?', [benjamin.lid]);
    await ben.say(trip.id, 'ten');
    await world.until(() => me.texts.contains('ten'));
  }, isOver: comes('receipt', 1, 'inactive'));
  await scene('after that', () async {
    await ben.say(trip.id, 'eleven');
    await world.until(() => me.texts.contains('eleven'));
  }, isOver: comes('receipt', 1, 'inactive'));
  await scene('somebody lost the key of a group', () async {
    ben.phone.db.run('DELETE FROM group_keys WHERE user = ?', [eva.lid]);
    await me.say(trip.id, 'twelve');
    await world.until(() => ben.texts.contains('twelve'));
    await me.say(trip.id, 'thirteen');
    await world.until(() => ben.texts.contains('thirteen'));
  }, isOver: comes('ack', 1, 'retry'));
  await scene('news', () async {
    server
      ..tellOfDevices(clara)
      ..deliver(device, callFrom(clara.address))
      ..changePhone(clara);
  }, isOver: comes('ack', 3));
  return scenes;
}
