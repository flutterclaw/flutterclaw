import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart' show CancelToken;

import '../connection/wa_server.dart';
import '../crypto/primitives.dart';
import '../noise/server_handshake.dart';
import '../wire/address.dart';
import '../wire/node.dart';
import 'fake_account.dart';
import 'fake_connection.dart';
import 'fake_files.dart';
import 'fake_keys.dart';
import 'fake_linking.dart';
import 'fake_people.dart';
import 'fake_phone.dart';
import 'fake_post.dart';

/// WhatsApp for tests, on this machine: a server that several clients connect to,
/// and people with phones who confirm links and write.
///
/// ```dart
/// final whatsApp = await FakeWhatsAppServer.start();
/// final eva = whatsApp.addAccount('34600000000', name: 'Eva');
/// final client = LinkedWhatsApp(db, server: whatsApp.address, …);
/// client.link(const WaLinkByCode('34600000000')).listen(…);
/// await eva.phone.typeCode(code);
/// ```
///
/// It speaks the real protocol with a root key of its own. It has no timers, and
/// start it outside of a zone with false time.
final class FakeWhatsAppServer {
  FakeWhatsAppServer._(this._http, this._startedAt) {
    _http.listen(_accept);
  }

  /// Messages are written from [at] on. Whoever reads them with a real clock has
  /// to give it, because an agent leaves old messages alone.
  static Future<FakeWhatsAppServer> start({DateTime? at}) async =>
      FakeWhatsAppServer._(
        await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
        at ?? DateTime.utc(2027, 1, 1, 0, 6, 40),
      );

  final HttpServer _http;
  final DateTime _startedAt;
  final CurveKeyPair _root = CurveKeyPair.generate();
  final CurveKeyPair _key = CurveKeyPair.generate();
  late final FakeKeys _keys = FakeKeys(this);
  late final FakeLinking _linking = FakeLinking(this);
  late final FakePost _post = FakePost(this, _startedAt);
  late final FakePeople _people = FakePeople(this);

  /// The files that people sent.
  late final FakeFiles files = FakeFiles(_http.port);

  final List<FakeWaAccount> accounts = [];
  final Map<WaAddress, FakeGroup> groups = {};

  /// All connections since the start, also those that are over.
  final List<FakeWaConnection> connections = [];

  /// What the next connections get in place of an answer: the number of a
  /// `failure`.
  final List<int> refusals = [];

  /// Older versions are refused with 405.
  int oldestRevision = 0;

  /// What the page of WhatsApp Web would say, and how often it was asked for.
  int? newestRevision;
  int revisionLookups = 0;

  /// Why nobody can look it up now.
  Exception? revisionTrouble;

  /// Whether the server shows a certificate that WhatsApp did not sign.
  bool isImpostor = false;

  /// Whether new connections get no stanza at all, not even an answer.
  bool isMute = false;

  /// Set it to keep new connections waiting before they are opened.
  Completer<void>? door;

  /// What the HTTP server says in place of opening a WebSocket.
  int? httpStatus;

  /// How many pictures a client can show.
  int refCount = 6;

  /// The error for a client that wants to be linked by code.
  int? codeRefusal;

  /// Whether people write under their LID, as they do more and more, or under their
  /// number. The other one comes along in both cases.
  bool writesWithLid = false;

  /// The next messages are refused with these numbers.
  final List<int> messageRefusals = [];

  /// What it says about the devices of a chat in place of the truth.
  String? hash;

  /// Whether messages get lost on their way to the server.
  bool losesMessages = false;

  /// The next query with this `xmlns` is refused with this number.
  final Map<String, int> queryRefusals = {};

  /// Queries with one of these as their `xmlns` get no answer.
  final Set<String> ignoredQueries = {};

  /// Answers to queries this server does not know, by their `xmlns`: the children of
  /// the result, or null to refuse it.
  final Map<String, List<WaNode>? Function(FakeWaDevice device, WaNode query)>
  answers = {};

  /// Where a client finds this server.
  late final WaServer address = WaServer(
    chat: Uri.parse('ws://127.0.0.1:${_http.port}/ws/chat'),
    rootKey: _root.publicKey,
    media: files.net,
    newestRevision: (CancelToken cancel) async {
      revisionLookups++;
      if (revisionTrouble case final trouble?) throw trouble;
      return newestRevision;
    },
  );

  FakeWaConnection get lastConnection => connections.last;
  Iterable<FakeWaConnection> get open => connections.where((c) => c.isOpen);

  FakeWaAccount addAccount(String number, {String? name}) {
    final lid = '${100000000000000 + accounts.length + 1}';
    final account = FakeWaAccount(this, number, lid, name ?? 'Somebody');
    accounts.add(account);
    account.phone.switchOn();
    return account;
  }

  /// A group with [members], of whom the first is the admin.
  FakeGroup addGroup(String title, List<FakeWaAccount> members) {
    final id = WaAddress(
      '12036300000000${groups.length + 1000}',
      domain: WaDomain.group,
    );
    return groups[id] = FakeGroup(id, title, [...members]);
  }

  FakeWaAccount? accountOf(WaAddress? address) => address == null
      ? null
      : accounts.where((account) => account.owns(address)).firstOrNull;

  FakeWaDevice? deviceOf(WaAddress? address) =>
      accountOf(address)?.devices[address!.device];

  /// Puts [stanza] into the queue of [device], and brings it when it listens.
  void deliver(FakeWaDevice device, WaNode stanza) =>
      _post.deliver(device, stanza);

  /// Takes what a phone sends, which has no connection here.
  void takeFrom(FakeWaDevice device, WaNode stanza) =>
      _post.take(device, stanza);

  /// Confirms a device that is waiting. See [FakeLinking.typeCode].
  Future<void> typeCode(FakeWaAccount account, String code) =>
      _linking.typeCode(account, code);
  Future<void> scan(FakeWaAccount account, String text) =>
      _linking.scan(account, text);

  /// [account] leaves [group], or somebody removes them. The others hear of it.
  void leave(FakeGroup group, FakeWaAccount account) =>
      _post.leave(group, account);

  /// The server tells that the devices of [account] are others now, which it does
  /// not do by itself here.
  void tellOfDevices(FakeWaAccount account, {FakeWaDevice? removed}) =>
      _people.tellOfDevices(account, removed: removed);

  /// The owner of [account] registers the number on a new phone, which knows
  /// nothing of the old one. All links are over.
  void changePhone(FakeWaAccount account) {
    account.linked.toList().forEach(removeDevice);
    account.phone.close();
    account.phone = FakeWaPhone(account)..switchOn();
    _people.tellOfNewPhone(account);
  }

  /// The owner ends the link of [device] on the phone.
  void removeDevice(FakeWaDevice device) {
    device.account.devices.remove(device.id);
    end(
      device,
      const WaNode(
        'stream:error',
        attributes: {'code': '401'},
        children: [
          WaNode('conflict', attributes: {'type': 'device_removed'}),
        ],
      ),
    );
  }

  /// Ends the connection of [device] with [why], by default without a word.
  void end(FakeWaDevice device, [WaNode? why]) {
    final connection = device.connection;
    if (connection == null) return;
    if (why != null) connection.send(why);
    unawaited(connection.close());
  }

  Future<void> close() async {
    for (final connection in open.toList()) {
      unawaited(connection.close());
    }
    await _http.close(force: true);
    for (final account in accounts) {
      account.phone.close();
    }
  }

  Future<void> _accept(HttpRequest request) async {
    if (request.uri.path.startsWith('/mms/')) return files.answer(request);
    if (httpStatus case final status?) {
      request.response.statusCode = status;
      return request.response.close().ignore();
    }
    await door?.future;
    // The connection closes it.
    // ignore: close_sinks
    final socket = await WebSocketTransformer.upgrade(request);
    final root = isImpostor ? CurveKeyPair.generate() : _root;
    connections.add(
      FakeWaConnection(
        socket,
        handshake: ServerHandshake(
          serverKey: _key,
          certificates: certificatesFor(_key.publicKey, root: root),
        ),
        onPayload: _greet,
        onStanza: _receive,
        onEnd: _forget,
      ),
    );
  }

  void _greet(FakeWaConnection connection) {
    if (isMute) {
      connection.isSilent = true;
      return;
    }
    final payload = connection.payload;
    final isOld = payload.userAgent!.version[2] < oldestRevision;
    if (isOld || refusals.isNotEmpty) {
      return _refuse(connection, isOld ? 405 : refusals.removeAt(0));
    }
    if (payload.pairing != null) return _linking.offer(connection);
    final device = accounts
        .where((account) => account.number == '${payload.username}')
        .firstOrNull
        ?.devices[payload.device];
    final key = device?.noiseKey;
    if (key == null || !constantTimeEquals(key, connection.noiseKey)) {
      return _refuse(connection, 401);
    }
    if (device!.isOnline) {
      end(
        device,
        const WaNode(
          'stream:error',
          children: [
            WaNode('conflict', attributes: {'type': 'replaced'}),
          ],
        ),
      );
    }
    device
      ..connection = connection
      ..isActive = false
      ..isCatchingUp = false;
    for (final waiting in device.queue) {
      waiting.isOut = false;
    }
    connection
      ..device = device
      ..send(
        WaNode(
          'success',
          attributes: {'t': '1798762000', 'lid': device.lidAddress.jid},
        ),
      )
      ..send(
        WaNode(
          'ib',
          children: [
            WaNode(
              'edge_routing',
              children: [WaNode.bytes('routing_info', _route)],
            ),
          ],
        ),
      );
  }

  static final Uint8List _route = Uint8List.fromList([8, 13, 8, 18]);

  void _refuse(FakeWaConnection connection, int reason) {
    connection.send(WaNode('failure', attributes: {'reason': '$reason'}));
    unawaited(connection.close());
  }

  void _forget(FakeWaConnection connection) {
    final device = connection.device;
    if (device != null && identical(device.connection, connection)) {
      device
        ..connection = null
        ..isActive = false;
    }
  }

  void _receive(FakeWaConnection connection, WaNode stanza) {
    final device = connection.device;
    final isQuery = stanza['type'] == 'get' || stanza['type'] == 'set';
    if (device == null) {
      if (stanza.child('pair-device-sign') case final sign?) {
        return _linking.finish(connection.pending!, sign);
      }
      if (stanza.tag != 'iq' || !isQuery) return;
      final (children, error) = stanza['xmlns'] == 'w:p'
          ? (null, null)
          : _linking.answer(connection, stanza);
      return connection.answer(stanza, children, error);
    }
    if (stanza.tag != 'iq') return _post.take(device, stanza);
    if (!isQuery || ignoredQueries.contains(stanza['xmlns'])) return;
    final (children, error) = _answer(device, stanza);
    connection.answer(stanza, children, error);
    if (stanza.child('active') != null) _post.wakeUp(device);
    if (stanza.child('remove-companion-device') != null) removeDevice(device);
  }

  /// The children of the result, or a number for the error.
  (List<WaNode>?, int?) _answer(FakeWaDevice device, WaNode query) {
    if (queryRefusals.remove(query['xmlns']) case final code?) {
      return (null, code);
    }
    switch (query['xmlns']) {
      case 'passive' || 'w:p':
        return (null, null);
      case 'md' when query.child('remove-companion-device') != null:
        return (null, null);
      case 'encrypt':
        return _keys.answer(device, query);
      case 'usync':
        return _people.devicesFor(query);
      case 'w:g2':
        return _people.groupsFor(device, query);
      case 'privacy':
        return _people.privacyFor(device, query);
      case 'w:m':
        return ([files.places()], null);
      default:
        final children = answers[query['xmlns']]?.call(device, query);
        return (children, children == null ? 501 : null);
    }
  }
}

/// What a test can send as the server, for example to a device.
WaNode fakeNotification(
  String type, {
  required String id,
  List<WaNode>? children,
  String from = waServer,
}) => WaNode(
  'notification',
  attributes: {'id': id, 'from': from, 'type': type, 't': '1798762000'},
  children: children,
);

/// [length] bytes that mean nothing.
Uint8List fakeBytes(int length) => Uint8List(length)..fillRange(0, length, 7);
