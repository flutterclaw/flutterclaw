import 'dart:async';
import 'dart:typed_data';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import 'api/client.dart';
import 'api/closed.dart';
import 'api/linking.dart';
import 'api/messages.dart';
import 'connection/conversation.dart';
import 'connection/online.dart';
import 'connection/sign_in.dart';
import 'connection/wa_connection.dart';
import 'connection/wa_server.dart';
import 'connection/wa_version.dart';
import 'linking/link_run.dart';
import 'messages/linked_conversation.dart';
import 'store/link_store.dart';
import 'store/whatsapp_db.dart';
import 'wire/address.dart';
import 'wire/node.dart';

final Logger _log = Logger('fc.whatsapp');

/// The account that this phone is a linked device of.
final class LinkedWhatsApp implements WhatsAppClient {
  /// [stayAwake] keeps the phone awake while something arrives. [server] and
  /// [conversation] are others only in a test. The client closes [_db] with itself.
  LinkedWhatsApp(
    this._db, {
    this._clock = const SystemClock(),
    this._stayAwake,
    WaServer? server,
    WaConversationMaker? conversation,
  }) : _server = server ?? WaServer() {
    _conversation =
        conversation?.call(_db, _clock) ??
        LinkedConversation(_db, _clock, _server.media);
  }

  /// Opens what is stored at [path], or begins there. [key] has 32 bytes and
  /// encrypts the keys in it.
  factory LinkedWhatsApp.open(
    String path, {
    required Uint8List key,
    Clock clock = const SystemClock(),
    WaStayAwake? stayAwake,
    WaServer? server,
  }) => LinkedWhatsApp(
    WhatsAppDb.open(path, key: key),
    clock: clock,
    stayAwake: stayAwake,
    server: server,
  );

  /// Set when the server said that the link is over. The keys stay until somebody
  /// links again or unlinks, but nobody knocks at the server with them any more.
  static const _ended = 'link ended';

  /// How long the server is told that the link is over.
  static const _unlinkPatience = Duration(seconds: 10);

  final WhatsAppDb _db;
  final Clock _clock;
  final WaStayAwake? _stayAwake;
  final WaServer _server;
  late final WaConversation _conversation;
  late final WaVersion _version = WaVersion(_db, _server);

  /// What uses the connection now, and how to end it.
  (CancelToken, Future<void>)? _busy;
  Online? _online;
  bool _isClosed = false;

  @override
  WaAccount? get account => _isClosed ? null : accountOf(_link);

  /// Null when there is none, or the server has ended it.
  DeviceLink? get _link {
    final link = _db.link.read();
    final isOver = link == null || !link.isLinked || _hasEnded;
    return isOver ? null : link;
  }

  bool get _hasEnded => _db.facts.read(_ended) != null;

  @override
  Stream<WaLinkStep> link(WaLinkWay way) {
    final cancel = CancelToken();
    late final StreamController<WaLinkStep> steps;
    Future<void> run(CancelToken cancel) async {
      final run = LinkRun(
        _db,
        server: _server,
        version: _version,
        clock: _clock,
        show: (step) {
          if (!steps.isClosed && !cancel.isCancelled) steps.add(step);
        },
        cancel: cancel,
      );
      try {
        await run.run(way);
      } on CancelledException {
        if (!steps.isClosed) steps.addError(const WaClosed(WaEnd.lost));
      } on WaClosed catch (closed) {
        if (run.isPaired) _noteEnd(closed);
        steps.addError(closed);
      } on Object catch (error, stack) {
        _log.severe('Linking failed: ${error.runtimeType}', null, stack);
        steps.addError(const WaClosed(WaEnd.lost));
      }
    }

    Future<void>? running;
    steps = StreamController(
      onListen: () {
        running = _alone(cancel, run);
        running!
            .then((_) {}, onError: steps.addError)
            .whenComplete(steps.close)
            .ignore();
      },
      // Whoever stops listening gets their future when nothing is left.
      onCancel: () async {
        cancel.cancel('nobody waits for the link');
        await running?.then((_) {}, onError: (Object _) {});
      },
    );
    return steps.stream;
  }

  @override
  Future<void> run(WaListener listener, CancelToken cancel) =>
      _alone(cancel, (cancel) => _connect(listener, cancel));

  @override
  Future<void> fetch(WaListener listener, CancelToken cancel) =>
      _alone(cancel, (cancel) => _connect(listener, cancel, onlyFetches: true));

  Future<void> _connect(
    WaListener listener,
    CancelToken cancel, {
    bool onlyFetches = false,
  }) async {
    for (var hasFollowed = false; ; hasFollowed = true) {
      final link = _link;
      if (link == null) throw const WaClosed(WaEnd.signedOut);
      final online = _online = Online(
        _db,
        server: _server,
        version: _version.current,
        clock: _clock,
        conversation: _conversation,
        stayAwake: _stayAwake,
      );
      try {
        return await online.run(
          link,
          listener,
          cancel,
          onlyFetches: onlyFetches,
        );
      } on WaClosed catch (closed) {
        // Once, and not again and again: if this version is too old as well, then
        // the protocol has changed.
        final isOld = closed.end == WaEnd.outdated && !hasFollowed;
        if (isOld && await _version.follow(cancel)) continue;
        _noteEnd(closed);
        rethrow;
      } finally {
        _online = null;
      }
    }
  }

  /// Remembers when the server says that this phone is not linked any more.
  void _noteEnd(WaClosed closed) {
    if (closed.end == WaEnd.signedOut) _db.facts.write(_ended, const [1]);
  }

  /// The server lets one connection of a device live, so nothing else may have one
  /// while [body] runs.
  Future<void> _alone(
    CancelToken outer,
    Future<void> Function(CancelToken cancel) body,
  ) async {
    if (_isClosed) throw const WaClosed(WaEnd.lost);
    if (_busy != null) throw StateError('Two connections at once');
    outer.throwIfCancelled();
    final cancel = outer.child();
    final over = Completer<void>();
    _busy = (cancel, over.future);
    try {
      await body(cancel);
    } on CancelledException {
      // Closed or unlinked from here, and not by whoever waits for this.
      if (!outer.isCancelled) throw const WaClosed(WaEnd.lost);
      rethrow;
    } finally {
      cancel.dispose();
      _busy = null;
      over.complete();
    }
  }

  /// Ends the connection, if there is one, and waits until it is over.
  Future<void> _stop() async {
    final busy = _busy;
    if (busy == null) return;
    busy.$1.cancel('stopped');
    await busy.$2;
  }

  @override
  Future<void> unlink(CancelToken cancel) async {
    final limit = cancel.child();
    final timer = Timer(_unlinkPatience, () => limit.cancel('took too long'));
    try {
      if (_link case final link?) await _tellUnlinked(link, limit);
    } on Exception catch (error) {
      _log.info('The server does not know of the end: ${error.runtimeType}');
    } finally {
      timer.cancel();
      limit.dispose();
      await _stop();
      _db.forgetEverything();
    }
  }

  /// Tells the server over the connection there is, or over one that is made for
  /// it.
  Future<void> _tellUnlinked(DeviceLink link, CancelToken cancel) async {
    if (_online?.connection case final connection? when connection.isOpen) {
      return _removeDevice(connection, link, cancel);
    }
    await _stop();
    await _alone(cancel, (cancel) async {
      final connection = await WaConnection.open(
        _server,
        link: link,
        payload: signInPayload(link, _version.current),
        clock: _clock,
        onStanza: (_, _) {},
        cancel: cancel,
      );
      try {
        await connection.signedIn;
        await _removeDevice(connection, link, cancel);
      } finally {
        await connection.close();
      }
    });
  }

  /// The server either answers or ends the connection, and both mean that it knows.
  static Future<void> _removeDevice(
    WaConnection connection,
    DeviceLink link,
    CancelToken cancel,
  ) async {
    final answer = connection.ask(
      WaNode(
        'iq',
        attributes: const {'to': waServer, 'type': 'set', 'xmlns': 'md'},
        children: [
          WaNode(
            'remove-companion-device',
            attributes: {'jid': link.me!.jid, 'reason': 'user_initiated'},
          ),
        ],
      ),
      cancel: cancel,
    );
    await Future.any([answer, connection.done]);
  }

  @override
  Future<void> close() async {
    if (_isClosed) return;
    _isClosed = true;
    await _stop();
    _db.close();
  }

  @override
  Future<WaSent> send(
    WaChatId chat,
    WaOutgoing message, {
    required CancelToken cancel,
  }) => _conversation.send(chat, message, cancel: cancel);

  @override
  Future<void> react(
    WaMessageKey message,
    String emoji, {
    required CancelToken cancel,
  }) => _conversation.react(message, emoji, cancel: cancel);

  @override
  Future<void> showTyping(WaChatId chat, {bool isRecording = false}) =>
      _conversation.showTyping(chat, isRecording: isRecording);

  @override
  Future<void> markRead(List<WaMessageKey> messages) =>
      _conversation.markRead(messages);

  @override
  Stream<Uint8List> download(WaFile file, CancelToken cancel) =>
      _conversation.download(file, cancel);

  @override
  Future<List<WaGroup>> groups(CancelToken cancel) =>
      _conversation.groups(cancel);
}
