import 'dart:async';
import 'dart:math';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../api/closed.dart';
import '../api/linking.dart';
import '../connection/key_upload.dart';
import '../connection/queries.dart';
import '../connection/sign_in.dart';
import '../connection/stanzas.dart';
import '../connection/wa_connection.dart';
import '../connection/wa_server.dart';
import '../connection/wa_version.dart';
import '../crypto/primitives.dart';
import '../signal/signal_sessions.dart';
import '../store/whatsapp_db.dart';
import '../wire/node.dart';
import 'code_linking.dart';
import 'link_draft.dart';
import 'pair_success.dart';
import 'qr_linking.dart';

final Logger _log = Logger('fc.whatsapp.link');

/// One attempt to link this phone, from the first connection to the moment when the
/// server knows the new device.
final class LinkRun implements LinkProgress {
  LinkRun(
    this._db, {
    required this._server,
    required this._version,
    required this._clock,
    required this._show,
    required this._cancel,
  }) : _draft = LinkDraft(_clock.now());

  /// How long the server may take for its first word.
  static const _offerPatience = Duration(seconds: 30);

  /// How long it may take to end the connection once the link is made.
  static const _restartPatience = Duration(seconds: 10);

  /// How often the first sign in is tried.
  static const _signIns = 3;

  final WhatsAppDb _db;
  final WaServer _server;
  final WaVersion _version;
  final Clock _clock;
  final void Function(WaLinkStep step) _show;
  final CancelToken _cancel;
  final LinkDraft _draft;
  late final LinkConfirmation _confirmation;
  WaConnection? _connection;
  Timer? _limit;
  bool _isExpired = false;

  /// Whether the owner confirmed, and the new link is the one that is stored.
  bool get isPaired => _isPaired;
  bool _isPaired = false;

  /// Throws a [WaClosed] or a [CancelledException].
  Future<void> run(WaLinkWay way) async {
    _confirmation = switch (way) {
      WaLinkByCode(:final number) => CodeLinking(number, _draft, this),
      WaLinkByQr() => QrLinking(_draft, this, _clock),
    };
    try {
      await _register();
    } finally {
      _limit?.cancel();
      _confirmation.stop();
    }
    await _signIn();
    _cancel.throwIfCancelled();
    _show(WaLinked(accountOf(_draft.link)!));
  }

  @override
  void show(WaLinkStep step) => _show(step);

  @override
  void expireAfter(Duration duration) {
    _limit?.cancel();
    _limit = Timer(duration, () {
      _isExpired = true;
      _connection?.end(const WaClosed(WaEnd.linkExpired));
    });
  }

  /// Connects as a new device until the owner has confirmed it.
  Future<void> _register() async {
    var hasFollowed = false;
    for (var losses = 0; ; losses++) {
      WaClosed closed;
      try {
        closed = await _attempt();
      } on WaClosed catch (failure) {
        closed = failure;
      }
      if (_isPaired) return;
      _cancel.throwIfCancelled();
      if (closed.end == WaEnd.outdated && !hasFollowed) {
        hasFollowed = true;
        if (await _version.follow(_cancel)) continue;
      }
      if (_isExpired) throw const WaClosed(WaEnd.linkExpired);
      final isLost = closed.end == WaEnd.lost || closed.end == WaEnd.restart;
      if (!isLost || !_confirmation.canGoOn) throw closed;
      await _cancel.delay(Duration(seconds: min(1 << min(losses, 3), 8)));
      if (_isExpired) throw const WaClosed(WaEnd.linkExpired);
    }
  }

  /// One connection. Gives or throws why it ended.
  Future<WaClosed> _attempt() async {
    var isOffered = false;
    Timer? patience;
    final connection = _connection = await WaConnection.open(
      _server,
      link: _draft.link,
      payload: registrationPayload(
        _draft.link,
        _draft.signedPreKey,
        _version.current,
      ),
      clock: _clock,
      cancel: _cancel,
      onStanza: (connection, stanza) {
        if (stanza.child('pair-device') != null) {
          isOffered = true;
          patience?.cancel();
        }
        _receive(connection, stanza);
      },
    );
    if (!isOffered) {
      patience = Timer(
        _offerPatience,
        () => connection.end(const WaClosed(WaEnd.lost, code: 408)),
      );
    }
    try {
      return await connection.done;
    } finally {
      patience?.cancel();
      _connection = null;
      await connection.close();
    }
  }

  void _receive(WaConnection connection, WaNode stanza) {
    if (_isPaired) return;
    switch (stanza.tag) {
      case 'iq' when stanza.child('pair-device') != null:
        connection.confirm(stanza);
        final refs = [
          for (final ref in stanza.child('pair-device')!.childrenNamed('ref'))
            ?ref.text,
        ];
        _guard(connection, () => _confirmation.offered(connection, refs));
      case 'iq' when stanza.child('pair-success') != null:
        _guard(connection, () async => _pair(connection, stanza));
      case 'notification':
        connection.acknowledge(stanza);
        _guard(connection, () => _confirmation.notified(connection, stanza));
      case 'ib':
        final route = stanza.child('edge_routing')?.child('routing_info');
        if (route?.bytes case final bytes? when isRoute(bytes)) {
          _draft.link = _draft.link.copyWith(routingInfo: bytes);
        }
    }
  }

  /// Runs [step], whose failure ends the attempt.
  void _guard(WaConnection connection, Future<void> Function() step) =>
      unawaited(
        step().then(
          (_) {},
          onError: (Object error) {
            if (!connection.isOpen) return;
            _log.warning('Linking failed: ${error.runtimeType}');
            connection.end(switch (error) {
              final WaClosed closed => closed,
              final WaRefused refused => refusedLink(refused),
              // The proof was made for another code, or by somebody else.
              CryptoFailure() ||
              FormatException() => const WaClosed(WaEnd.linkExpired),
              _ => const WaClosed(WaEnd.lost),
            });
          },
        ),
      );

  /// The owner confirmed. The link is on the disk before the server hears that this
  /// phone knows: the other way round it could have a device that nobody has the
  /// keys of.
  void _pair(WaConnection connection, WaNode stanza) {
    final (link, answer) = readPairSuccess(stanza, _draft.link);
    final revision = _version.found;
    _db.forgetEverything(
      then: () {
        _version.found = revision;
        _db.link.write(link);
        _db.preKeys.addSigned(_draft.signedPreKey, isUploaded: true);
        if (link.lid case final lid? when lid.isLid) {
          SignalSessions(
            _db,
            identity: link.identity,
            registrationId: link.registrationId,
          ).learnPair(link.me!.bare, lid.bare);
        }
      },
    );
    _draft.link = link;
    _isPaired = true;
    _limit?.cancel();
    _confirmation.stop();
    connection.send(answer);
    _log.info('This phone was linked');
    _show(const WaLinking());
    _limit = Timer(
      _restartPatience,
      () => connection.end(const WaClosed(WaEnd.restart)),
    );
  }

  /// Signs in for the first time and brings the keys to the server, so that others
  /// can write to this phone. Messages stay at the server: nobody listens yet.
  ///
  /// The link is made already. When the network fails now, the next connection does
  /// the same.
  Future<void> _signIn() async {
    for (var tries = 1; ; tries++) {
      try {
        return await _signInOnce();
      } on WaClosed catch (closed) {
        _cancel.throwIfCancelled();
        if (closed.needsOwner) rethrow;
        _log.info('The first sign in failed: $closed');
      } on Exception catch (error) {
        _cancel.throwIfCancelled();
        _log.info('The keys were not uploaded: ${error.runtimeType}');
      }
      if (tries == _signIns) return;
      await _cancel.delay(Duration(seconds: tries));
    }
  }

  Future<void> _signInOnce() async {
    final link = _draft.link;
    final connection = await WaConnection.open(
      _server,
      link: link,
      payload: signInPayload(link, _version.current),
      clock: _clock,
      cancel: _cancel,
      onStanza: (_, _) {},
    );
    try {
      await connection.signedIn;
      await KeyUpload(_db, link, connection, _clock).refill();
    } finally {
      await connection.close();
    }
  }
}
