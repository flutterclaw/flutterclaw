import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart' show CancelToken;
import 'package:fc_whatsapp/src/api/client.dart';
import 'package:fc_whatsapp/src/api/linking.dart';
import 'package:fc_whatsapp/src/api/messages.dart';
import 'package:fc_whatsapp/src/store/whatsapp_db.dart';
import 'package:fc_whatsapp/src/whatsapp_client.dart';
import 'package:fc_whatsapp/src/wire/node.dart';
import 'package:fc_whatsapp/testing.dart';

import '../outline.dart';

// Lets the client of upstream and ours talk to each other through the fake server,
// and writes down what upstream sends. Upstream is a device of Eva, and ours of
// Benjamin. It fails when one does not understand the other.
//
// UPSTREAM=file:///…/node_modules/baileys/lib/ \
//   dart run test/conformance/upstream/record.dart test/conformance/exchange.json

/// How long one side waits for the other. Upstream has timers of its own.
const Duration _patience = Duration(seconds: 20);

final class _Upstream {
  _Upstream._(this._process) {
    _process.stderr.transform(utf8.decoder).listen(stderr.write);
    _process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) => _events.add(jsonDecode(line) as Map<String, Object?>),
        );
  }

  /// Starts it and links it to [account], by code when [byCode].
  static Future<_Upstream> start(
    FakeWhatsAppServer server,
    FakeWaAccount account, {
    bool byCode = false,
  }) async {
    final key = [
      for (final byte in server.address.rootKey)
        byte.toRadixString(16).padLeft(2, '0'),
    ].join();
    final upstream = _Upstream._(
      await Process.start('node', [
        '${File.fromUri(Platform.script).parent.path}/drive.mjs',
        '${server.address.chat.port}',
        key,
        byCode ? account.number : 'qr',
      ]),
    );
    final shown = await upstream._next(byCode ? 'code' : 'qr');
    await (byCode
        ? account.phone.typeCode(shown['code']! as String)
        : account.phone.scan(shown['text']! as String));
    await upstream._next('open');
    return upstream;
  }

  final Process _process;
  final List<Map<String, Object?>> _events = [];
  int _calls = 0;

  Future<Map<String, Object?>> _next(String event) async {
    bool isIt(Map<String, Object?> one) => one['event'] == event;
    await _until(() => _events.any(isIt), event);
    return _events.firstWhere(isIt);
  }

  Future<void> call(String method, List<Object?> args) async {
    final id = ++_calls;
    _process.stdin.writeln(
      jsonEncode({'id': id, 'method': method, 'args': args}),
    );
    bool isIt(Map<String, Object?> one) => one['id'] == id;
    await _until(() => _events.any(isIt), method);
    final answer = _events.firstWhere(isIt);
    if (answer['event'] != 'done') throw StateError('$method: $answer');
  }

  /// The key of the message in which [text] stands, once it is here.
  Future<Object> keyOf(String text) async {
    bool isIt(Map<String, Object?> one) =>
        one['event'] == 'message' && jsonEncode(one['message']).contains(text);
    await _until(() => _events.any(isIt), text);
    return _events.firstWhere(isIt)['key']!;
  }

  void stop() => _process.kill();
}

final class _Listener implements WaListener {
  final List<WaMessage> messages = [];

  @override
  void onReady(WaAccount account) {}

  @override
  Future<void> onMessage(WaMessage message) async => messages.add(message);

  Future<WaMessage> message(bool Function(WaMessage message) isIt) async {
    await _until(() => messages.any(isIt), 'a message');
    return messages.firstWhere(isIt);
  }

  Future<WaMessage> saying(String text) =>
      message((message) => message.text == text);
}

Future<void> _until(bool Function() condition, String what) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > _patience) throw StateError('Never happened: $what');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<void> main(List<String> args) async {
  try {
    await _record(args.single);
    exit(0);
  } on Object catch (error, stack) {
    stderr.writeln('$error\n$stack');
    exit(1);
  }
}

Future<void> _record(String path) async {
  final server = await FakeWhatsAppServer.start();
  final eva = server.addAccount('12025550101', name: 'Eva');
  final benjamin = server.addAccount('12025550102', name: 'Benjamin');
  final clara = server.addAccount('12025550103', name: 'Clara');
  final trip = server.addGroup('Trip', [eva, benjamin, clara]);
  final scenes = <String, List<List<String>>>{};

  // Whoever links by code only tells how that goes.
  final byCode = await _Upstream.start(server, clara, byCode: true);
  scenes['link by code'] = _heardBy(server, clara, ofLinking: true);
  byCode.stop();
  await _until(() => !clara.linked.single.isOnline, 'the end of the first');
  server.removeDevice(clara.linked.single);

  final upstream = await _Upstream.start(server, eva);
  scenes['link by picture'] = _heardBy(server, eva, ofLinking: true);
  // The last thing it says about itself.
  final device = eva.linked.single;
  await _until(
    () => device.connection!.heard.any((one) => one.tag == 'presence'),
    'presence',
  );
  scenes['begin'] = _heardBy(server, eva);

  final db = WhatsAppDb.memory();
  final client = LinkedWhatsApp(db, server: server.address);
  await for (final step in client.link(const WaLinkByQr())) {
    if (step is WaShowQr) unawaited(benjamin.phone.scan(step.text));
  }
  final ours = _Listener();
  client.run(ours, CancelToken.never).ignore();
  await _until(() => benjamin.linked.single.isActive, 'our client');

  Future<void> say(WaChatId to, String text) => client.send(
    to,
    WaOutgoing(id: newWaMessageId(), text: text),
    cancel: CancelToken.never,
  );

  /// Everything upstream sends during [body] and until [isOver].
  Future<void> scene(
    String name,
    Future<void> Function() body, {
    bool Function(WaNode stanza)? isOver,
  }) async {
    final heard = device.connection!.heard;
    final before = heard.length;
    await body();
    if (isOver != null) {
      await _until(() => heard.skip(before).any(isOver), name);
    }
    // Answers to receipts come a little later, and there are always some.
    await Future<void>.delayed(const Duration(milliseconds: 400));
    final outliner = Outliner();
    scenes[name] = [for (final one in heard.skip(before)) outliner.of(one)];
    stdout.writeln('$name: ${scenes[name]!.length}');
  }

  final toBenjamin = benjamin.address.jid;
  final toTrip = trip.id.jid;
  Future<void> text(String to, String text) => upstream.call('sendMessage', [
    to,
    {'text': text},
  ]);

  await scene('a first message', () async {
    await text(toBenjamin, 'one');
    await ours.saying('one');
  }, isOver: (one) => one.child('tokens') != null);
  await scene('a message arrives', () async {
    await say(eva.address.chatId, 'two');
    await upstream.keyOf('two');
  });
  await scene('a second message', () async {
    await text(toBenjamin, 'three');
    await ours.saying('three');
  });
  await scene('a reaction', () async {
    await upstream.call('sendMessage', [
      toBenjamin,
      {
        'react': {'text': '\u{1F44D}', 'key': await upstream.keyOf('two')},
      },
    ]);
  });
  await scene('a picture', () async {
    await upstream.call('sendFile', [
      toBenjamin,
      {'image': 'hex:010203', 'caption': 'a picture'},
    ]);
    await ours.saying('a picture');
  });
  await scene('to oneself', () => text(eva.address.jid, 'a note'));
  await scene('by lid', () async {
    await text(benjamin.lidAddress.jid, 'four');
    await ours.saying('four');
  });
  await scene('the owner writes on the phone', () async {
    eva.phone.say(benjamin.address, 'from the phone');
    await upstream.keyOf('from the phone');
  });
  await scene('a first file to a group', () async {
    await upstream.call('sendFile', [
      toTrip,
      {'audio': 'hex:010203', 'ptt': true, 'seconds': 1},
    ]);
    await ours.message((message) => message.files.isNotEmpty);
  });
  await scene('to a group', () async {
    await text(toTrip, 'five');
    await ours.saying('five');
  });
  await scene('a message of a group arrives', () async {
    await say(trip.id.chatId, 'six');
    await upstream.keyOf('six');
  });
  await scene('a reaction in a group', () async {
    await upstream.call('sendMessage', [
      toTrip,
      {
        'react': {'text': '\u{1F44D}', 'key': await upstream.keyOf('six')},
      },
    ]);
  });
  await scene('read', () async {
    await say(eva.address.chatId, 'seven');
    await upstream.call('readMessages', [
      [await upstream.keyOf('two'), await upstream.keyOf('seven')],
    ]);
  }, isOver: (one) => one['type'] == 'read');
  await scene('read in a group', () async {
    await upstream.call('readMessages', [
      [await upstream.keyOf('six')],
    ]);
  }, isOver: (one) => one['type'] == 'read');
  await scene('typing', () async {
    await upstream.call('sendPresenceUpdate', ['composing', toBenjamin]);
    await upstream.call('sendPresenceUpdate', ['recording', toBenjamin]);
    await upstream.call('sendPresenceUpdate', [
      'composing',
      benjamin.lidAddress.jid,
    ]);
    await upstream.call('sendPresenceUpdate', ['composing', toTrip]);
  });
  await scene('somebody lost their session', () async {
    db.run('DELETE FROM sessions WHERE user = ?', [eva.lid]);
    await text(toBenjamin, 'eight');
    await ours.saying('eight');
  });
  await scene('the session is lost', () async {
    await upstream.call('forget', ['session', benjamin.lid]);
    await say(eva.address.chatId, 'nine');
    await upstream.keyOf('nine');
  });
  await scene('the key of a group is lost', () async {
    await upstream.call('forget', ['sender-key', benjamin.lid]);
    await say(trip.id.chatId, 'ten');
    await upstream.keyOf('ten');
  });
  await scene('after that', () async {
    await say(trip.id.chatId, 'eleven');
    await upstream.keyOf('eleven');
  });
  await scene('somebody lost the key of a group', () async {
    db.run('DELETE FROM group_keys WHERE user = ?', [eva.lid]);
    await text(toTrip, 'twelve');
    await ours.saying('twelve');
    await text(toTrip, 'thirteen');
    await ours.saying('thirteen');
  });
  await scene('news', () async {
    server
      ..tellOfDevices(clara)
      ..deliver(device, callFrom(clara.address))
      ..changePhone(clara);
  });

  File(path).writeAsStringSync(
    '${const JsonEncoder.withIndent(' ').convert({'about': 'What the client of baileys 7.3.1 sent as a device of Eva', 'scenes': scenes})}\n',
  );
  await client.close();
  upstream.stop();
}

/// What the device of [account] sent since it connected, or before that, while it
/// was being linked.
List<List<String>> _heardBy(
  FakeWhatsAppServer server,
  FakeWaAccount account, {
  bool ofLinking = false,
}) {
  final outliner = Outliner();
  final key = '${account.linked.single.noiseKey}';
  return [
    for (final connection in server.connections)
      if ('${connection.noiseKey}' == key &&
          (connection.payload.pairing != null) == ofLinking)
        for (final stanza in connection.heard)
          // Numbers for statistics, which no other client sends.
          if (stanza.child('unified_session') == null) outliner.of(stanza),
  ];
}
