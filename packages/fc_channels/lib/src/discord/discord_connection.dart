import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:fc_core/fc_core.dart';
import 'package:logging/logging.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/channel_event.dart';
import '../shared/seen_places.dart';
import 'discord_api.dart';
import 'discord_commands.dart';
import 'discord_context.dart';
import 'discord_interactions.dart';
import 'discord_session.dart';

final _log = Logger('fc.channels.discord');

/// Where the identify history is remembered.
const discordIdentifyKey = 'discord_identifies';

/// One gateway connection, from `HELLO` until it is lost or cancelled.
final class DiscordConnection {
  DiscordConnection(
    this._context,
    this._session,
    this._link, {
    required bool resume,
  }) : _isResuming = resume;

  /// Guild structure, guild messages, direct messages and, privileged, the
  /// content of messages. Interactions need no intent.
  static const intents = 1 << 0 | 1 << 9 | 1 << 12 | 1 << 15;

  /// How long a new session must live to show that identifying works.
  static const _provenAfter = Duration(seconds: 60);

  /// Requests for what came while there was no session.
  static const _placesToRead = 10;

  final DiscordContext _context;
  final DiscordSession _session;
  final ChannelLink _link;
  final bool _isResuming;

  final Completer<void> _end = Completer();

  /// Completed when nothing of [run] is left.
  final Completer<void> _over = Completer();
  final CancelToken _scope = CancelToken();
  final Set<Future<void>> _requests = {};
  late final SeenPlaces _places = SeenPlaces(_link, _context.setup.standingOf);
  Future<void> _queue = Future.value();
  IoMessageSocket? _socket;
  Timer? _step;
  Timer? _heartbeat;
  Duration _interval = Duration.zero;

  /// When the next heartbeat is due, by the clock that counts sleep.
  Duration _beatAt = Duration.zero;
  Duration? _identifiedAt;
  bool _isAwaitingAck = false;
  String _botId = '';

  Clock get _clock => _context.setup.clock;

  /// Returns when [cancel] fires; otherwise throws the [ChannelProblem] that
  /// ended the connection, or the error of `ChannelLink.receive`.
  Future<void> run(Uri url, CancelToken cancel) async {
    _botId = _session.account?.id ?? '';
    final unhook = cancel.onCancel((_) => _finish());
    StreamSubscription<String>? frames;
    try {
      final socket = await _connect(url, cancel);
      _socket = socket;
      frames = socket.messages.listen(_onFrame);
      unawaited(socket.done.then(_onClosed));
      _awaitStep('Discord did not greet the connection');
      await _end.future;
    } finally {
      unhook();
      _step?.cancel();
      _heartbeat?.cancel();
      final identifiedAt = _identifiedAt;
      if (identifiedAt != null &&
          _session.isResumable &&
          (cancel.isCancelled ||
              _clock.elapsed() - identifiedAt >= _provenAfter)) {
        _proven();
      }
      _scope.cancel();
      await frames?.cancel();
      // Any code but 1000 and 1001 keeps the session resumable.
      await _socket?.close(4000);
      await _queue;
      await Future.wait([..._requests]);
      _over.complete();
    }
  }

  Future<IoMessageSocket> _connect(Uri url, CancelToken cancel) async {
    final connecting = IoMessageSocket.connect(
      url,
      client: _context.setup.http.raw,
    );
    try {
      return await cancel.race(connecting);
    } on CancelledException {
      connecting.then((late) => late.close(4000), onError: (_) {}).ignore();
      rethrow;
    } on Exception catch (error) {
      // The message can hold the address, which is not for the owner.
      _log.fine('Gateway not reached: ${error.runtimeType}');
      _session.reachesResumeUrl = false;
      throw const ChannelProblem.passing(
        'The Discord gateway is unreachable',
        fault: ChannelFault.unreachable,
      );
    }
  }

  void _awaitStep(String problem) {
    _step?.cancel();
    _step = Timer(_context.stepTimeout, () => _fail(problem));
  }

  void _finish([Object? error, StackTrace? stack]) {
    if (_end.isCompleted) return;
    if (error == null) {
      _end.complete();
    } else {
      _end.completeError(error, stack);
      _end.future.ignore();
    }
  }

  void _fail(String message, {Duration? retryAfter}) =>
      _finish(ChannelProblem.passing(message, retryAfter: retryAfter));

  void _send(int op, Object? data) =>
      _socket?.send(jsonEncode({'op': op, 'd': data}));

  void _onFrame(String text) {
    if (_end.isCompleted) return;
    final frame = tryDecodeJsonObject(text);
    if (frame == null) return;
    switch (frame.integer('op')) {
      case 0:
        _onDispatch(frame);
      case 1:
        // Asked for by Discord, outside the rhythm that detects dead links.
        _send(1, _session.sequence);
      case 7:
        _fail('Discord asked to reconnect', retryAfter: Duration.zero);
      case 9:
        _onInvalidSession(isResumable: frame['d'] == true);
      case 10:
        _onHello(frame.object('d')?.integer('heartbeat_interval'));
      case 11:
        _isAwaitingAck = false;
        final identifiedAt = _identifiedAt;
        if (identifiedAt != null &&
            _clock.elapsed() - identifiedAt >= _provenAfter) {
          _identifiedAt = null;
          _proven();
        }
    }
  }

  void _onHello(int? milliseconds) {
    if (milliseconds == null || milliseconds <= 0 || _heartbeat != null) return;
    _session.reachesResumeUrl = true;
    _awaitStep('Discord did not start the session');
    _interval = Duration(milliseconds: milliseconds);
    // Spreads out clients that reconnect at the same moment.
    _beatIn(_interval * _context.setup.random.nextDouble());
    if (_isResuming) {
      _session.failedResumes++;
      _send(6, {
        'token': _context.api.token,
        'session_id': _session.id,
        'seq': _session.resumeSequence,
      });
    } else {
      _identifiedAt = _clock.elapsed();
      _context.budget.identified();
      _link.remember(discordIdentifyKey, _context.budget.encode());
      _send(2, {
        'token': _context.api.token,
        'intents': intents,
        'properties': {
          'os': Platform.operatingSystem,
          'browser': 'flutterclaw',
          'device': 'flutterclaw',
        },
      });
    }
  }

  void _beat() {
    if (_isAwaitingAck) {
      _fail('Discord stopped answering');
      return;
    }
    _isAwaitingAck = true;
    _send(1, _session.sequence);
    _beatIn(_interval);
  }

  void _beatIn(Duration wait) {
    _heartbeat?.cancel();
    _beatAt = _clock.elapsed() + wait;
    _heartbeat = Timer(wait, _beat);
  }

  /// Sends a heartbeat the phone has slept through. Discord drops whoever
  /// misses more than one, without a word that could reach a sleeping phone.
  Future<void> check() async {
    if (_heartbeat == null || _end.isCompleted) return;
    final late = _clock.elapsed() - _beatAt;
    if (late > _interval) {
      _fail('The phone slept too long for Discord');
      await _over.future;
    } else if (late > Duration.zero) {
      _beat();
    }
  }

  void _proven() {
    _context.budget.worked();
    _link.remember(discordIdentifyKey, _context.budget.encode());
  }

  void _onInvalidSession({required bool isResumable}) {
    if (!isResumable) _session.id = null;
    final wait = 1000 + _context.setup.random.nextInt(4000);
    _fail(
      'Discord ended the session',
      retryAfter: Duration(milliseconds: wait),
    );
  }

  ChannelProblem get _cannotRead => ChannelProblem.needsOwner(
    discordIntentProblem(_session.applicationId),
    fault: ChannelFault.messageContentIntent,
    details: [discordIntentPage(_session.applicationId)],
  );

  void _onClosed(SocketClose close) {
    switch (close.code) {
      case 4004:
        _session.id = null;
        _finish(
          const ChannelProblem.needsOwner(
            discordTokenProblem,
            fault: ChannelFault.tokenRejected,
          ),
        );
      case 4014:
        _session.id = null;
        _finish(_cannotRead);
      case 4010 || 4011:
        _session.id = null;
        _finish(
          const ChannelProblem.needsOwner(
            'This bot is in too many servers for one connection. Use a bot '
            'that is in fewer than 2500 servers.',
            fault: ChannelFault.tooManyServers,
          ),
        );
      case 4012 || 4013:
        _session.id = null;
        _finish(
          const ChannelProblem.needsOwner(
            'Discord no longer accepts how this app connects. Update the app.',
            fault: ChannelFault.appOutdated,
          ),
        );
      case 4003 || 4007 || 4009:
        _session.id = null;
        _fail('The Discord session expired');
      default:
        _fail('The connection to Discord was lost (${close.code})');
    }
  }

  void _onDispatch(JsonMap frame) {
    final number = frame.integer('s');
    final type = frame.str('t') ?? '';
    final data = frame.object('d') ?? const {};
    if (number != null) _session.sequence = number;
    // While a session is resumed, the events that were missed come first.
    if (_isResuming) _step?.cancel();
    switch (type) {
      case 'READY':
        _onReady(data);
      case 'RESUMED':
        _session.failedResumes = 0;
        final account = _session.account;
        if (account != null) _link.connected(account);
      case 'MESSAGE_CREATE' || 'INTERACTION_CREATE':
        if (number != null) _session.unstored(number);
        // Interactions are answered now: Discord gives three seconds.
        final deferred = type == 'INTERACTION_CREATE'
            ? _track(
                deferInteraction(
                  data,
                  api: _context.api,
                  replies: _context.replies,
                  applicationId: _session.applicationId,
                  cancel: _scope,
                ),
              )
            : null;
        _queue = _queue
            .then((_) async {
              await deferred;
              await _deliver(type, data, number);
            })
            .catchError(_finish);
      default:
        _context.directory.note(type, data, _botId);
    }
  }

  void _onReady(JsonMap data) {
    final user = data.object('user');
    final id = user?.str('id');
    final resume = data.str('resume_gateway_url');
    if (id == null) return;
    _step?.cancel();
    _botId = id;
    final account = ChannelAccount(
      id: id,
      name: '@${user?.str('username') ?? id}',
    );
    _session
      ..account = account
      ..applicationId = data.object('application')?.str('id') ?? id
      ..id = data.str('session_id')
      ..resumeUrl = resume == null ? null : Uri.tryParse(resume);
    // Discord starts no session without the right to read.
    _link.limited(null);
    if (_places.isEmpty) {
      _link.connected(account);
    } else {
      _queue = _queue
          .then((_) async {
            await _catchUp();
            if (!_end.isCompleted) _link.connected(account);
          })
          .catchError(_finish);
    }
    _track(
      syncDiscordCommands(_context.api, _link, _session.applicationId!, _scope),
    );
  }

  /// A new session begins with what happens from now on, but Discord keeps what
  /// was written before. New messages wait for it.
  Future<void> _catchUp() async {
    final List<JsonMap> missed;
    try {
      missed = await _context.history.missed(
        _places,
        most: _placesToRead,
        now: _clock.now(),
        cancel: _scope,
      );
    } on CancelledException {
      return; // The connection is ending.
    }
    for (final message in missed) {
      await _deliver('MESSAGE_CREATE', message, null);
    }
  }

  /// Keeps a request so that [run] does not return before it ended.
  Future<void> _track(Future<void> request) {
    late final Future<void> tracked;
    tracked = () async {
      try {
        await request;
      } on CancelledException {
        // The connection is ending.
      } on Object catch (error, stack) {
        _finish(error, stack);
      }
    }().whenComplete(() => _requests.remove(tracked));
    _requests.add(tracked);
    return tracked;
  }

  Future<void> _deliver(String type, JsonMap data, int? number) async {
    // What is skipped here stays unstored and comes again with the resume.
    if (_end.isCompleted) return;
    void stored() {
      if (number != null) _session.stored(number);
    }

    ChannelEvent? event;
    try {
      event = type == 'MESSAGE_CREATE'
          ? await _context.events.message(
              data,
              botId: _botId,
              cancel: _scope,
              onSight: ({required hasText}) =>
                  _link.limited(hasText ? null : _cannotRead),
            )
          : _context.events.interaction(
              data,
              commandNames: {
                for (final command in _link.commands)
                  discordCommandName(command.name): command.name,
              },
            );
    } on CancelledException {
      rethrow;
    } on ChannelProblem {
      rethrow;
    } on Object catch (error, stack) {
      // Replayed, it would fail the same way and stop everything behind it.
      _log.severe('A $type could not be read', error.runtimeType, stack);
    }
    final received = event;
    if (received == null) {
      stored();
      return;
    }
    // Not awaited: events are handed over in order, not one at a time.
    unawaited(
      Future.sync(
        () => type == 'MESSAGE_CREATE' && received is MessageReceived
            ? _places.hand(received, server: data.str('guild_id'))
            : _link.receive(received),
      ).then((_) => stored(), onError: _finish),
    );
  }
}
