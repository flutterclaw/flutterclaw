import 'dart:async';

import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../adapter/channel_adapter.dart';
import '../adapter/service_client.dart';
import 'signal_api.dart';
import 'signal_changes.dart';
import 'signal_envelope.dart';
import 'signal_memory.dart';
import 'signal_outbound.dart';
import 'signal_receiver.dart';

/// The connection to one number of a signal-cli-rest-api server.
final class SignalAdapter
    implements
        ChannelAdapter,
        ChannelReactions,
        ChannelChanges,
        ChecksConnection {
  SignalAdapter({
    required this._api,
    required this._http,
    required this._clock,
    PhrasesNow phrases = inEnglish,
    SignalMemory? memory,
  }) : _memory = memory ?? SignalMemory() {
    _outbound = SignalOutbound(
      api: _api,
      memory: _memory,
      clock: _clock,
      phrases: phrases,
    );
    _changes = SignalChanges(
      api: _api,
      memory: _memory,
      clock: _clock,
      phrases: phrases,
      outbound: _outbound,
    );
  }

  final SignalApi _api;
  final ServiceClient _http;
  final Clock _clock;
  final SignalMemory _memory;
  late final SignalOutbound _outbound;
  late final SignalChanges _changes;

  /// Two receivers would share the messages between them.
  final Mutex _receiving = Mutex();
  bool _running = false;
  SignalReceiver? _receiver;

  /// Whether the server was last seen in a json-rpc mode.
  bool _isLive = false;

  @override
  Future<void> run(ChannelLink link, CancelToken cancel) async {
    _running = true;
    try {
      await _receiving.run(
        () => _receive(link, cancel, (receiver) async {
          void connected() => link.connected(
            ChannelAccount(id: _api.number, name: _api.number),
          );
          if (_isLive) {
            await receiver.listen(onOpen: connected, cancel: cancel);
          } else {
            connected();
            await receiver.poll(cancel);
          }
        }),
      );
    } finally {
      _running = false;
    }
  }

  @override
  Future<void> checkConnection() => _receiver?.check() ?? Future.value();

  @override
  Future<void> sync(ChannelLink link, CancelToken cancel) async {
    if (_running) return;
    await _receiving.run(
      () => _receive(link, cancel, (receiver) async {
        // A server in a json-rpc mode keeps nothing for later.
        if (!_isLive) await receiver.drain(cancel);
      }),
    );
  }

  Future<void> _receive(
    ChannelLink link,
    CancelToken cancel,
    Future<void> Function(SignalReceiver receiver) body,
  ) async {
    try {
      cancel.throwIfCancelled();
      _isLive = await _api.probe(cancel);
      // Kept across restarts, so that mentions of this account are recognized
      // before it has said anything.
      final key = 'uuid.${_api.number}';
      _memory.uuid ??= link.recall(key);
      try {
        await body(
          _receiver = SignalReceiver(
            api: _api,
            envelopes: SignalEnvelopes(
              api: _api,
              memory: _memory,
              commands: link.commands,
            ),
            memory: _memory,
            link: link,
            http: _http,
            clock: _clock,
          ),
        );
      } finally {
        _receiver = null;
        final uuid = _memory.uuid;
        if (uuid != null && uuid != link.recall(key)) link.remember(key, uuid);
      }
    } on CancelledException {
      if (!cancel.isCancelled) rethrow;
    }
  }

  @override
  Future<SendOutcome> send(
    OutgoingMessage message, {
    String? preview,
    required CancelToken cancel,
  }) => _outbound.send(message, cancel: cancel);

  @override
  Future<SendOutcome> change(
    OutgoingMessage message, {
    required CancelToken cancel,
  }) => _changes.change(message, cancel: cancel);

  @override
  Future<String?> showPreview(
    DeliveryTarget target,
    String text, {
    String? current,
    required CancelToken cancel,
  }) async => null;

  @override
  Future<void> dropPreview(
    DeliveryTarget target,
    String preview, {
    required CancelToken cancel,
  }) async {}

  @override
  Future<void> showTyping(
    DeliveryTarget target, {
    required CancelToken cancel,
  }) => _outbound.showTyping(target, isLive: _isLive, cancel: cancel);

  @override
  Future<void> markSeen(
    DeliveryTarget target,
    String messageId, {
    required CancelToken cancel,
  }) => _outbound.markSeen(target, messageId, isLive: _isLive, cancel: cancel);

  @override
  Future<String> ask(
    DeliveryTarget target,
    String text,
    List<ChannelButton> buttons, {
    required CancelToken cancel,
  }) => throw UnsupportedError('Signal has no buttons');

  @override
  Future<void> closeQuestion(
    DeliveryTarget target,
    String messageId,
    String text, {
    required CancelToken cancel,
  }) => throw UnsupportedError('Signal has no buttons');
}
