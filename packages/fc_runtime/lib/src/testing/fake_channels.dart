import 'dart:async';

import 'package:fc_core/fc_core.dart';

import '../api/catalog.dart';
import '../api/channel.dart';
import '../api/channel_linking.dart';
import '../api/message_change.dart';

/// One connected channel that keeps what was sent.
final class FakeChannels implements ChannelHub {
  FakeChannels({this.id = 'telegram'});

  final String id;

  /// What the messenger can do with a message afterwards.
  Set<MessageAct> abilities = {...MessageAct.values};

  /// What went out, in order.
  final List<OutgoingMessage> sent = [];

  /// Answers [send]. Return a [SendDeferred] and the like to see what the
  /// runtime makes of it.
  Future<SendOutcome> Function(OutgoingMessage message, CancelToken cancel)
  onSend = (_, _) async => const SendSucceeded(['1']);

  bool _isOnline = true;
  final Map<String, JsonMap> _settings = {};
  final StreamController<void> _changes = StreamController.broadcast(
    sync: true,
  );

  bool get isOnline => _isOnline;

  set isOnline(bool value) {
    _isOnline = value;
    notifyChanged();
  }

  void notifyChanged() => _changes.add(null);

  @override
  Stream<void> get changes => _changes.stream;

  @override
  List<ChannelView> get channels => [
    ChannelView(
      id: id,
      name: id,
      isConfigured: true,
      isEnabled: true,
      state: _isOnline ? 'connected' : 'reconnecting',
      pendingPairings: requests.length,
      changes: abilities,
    ),
  ];

  @override
  bool canSend(String channel) => _isOnline && channel == id;

  @override
  Future<SendOutcome> send(OutgoingMessage message, {CancelToken? cancel}) {
    sent.add(message);
    return onSend(message, cancel ?? CancelToken.never);
  }

  /// What [chatMeant] answers, such as the person behind a phone number.
  ({String id, String name})? Function(String text) onChatMeant = (_) => null;

  @override
  ({String id, String name})? chatMeant(String channel, String text) =>
      channel == id ? onChatMeant(text) : null;

  /// What [idsOf] answers, such as the id under which the owner writes, whom the
  /// settings name by their number. Null leaves it to the settings.
  Set<String>? Function(Set<String>? people) onIdsOf = (_) => null;

  @override
  Set<String>? idsOf(String channel, {Set<String>? people}) =>
      channel == id ? onIdsOf(people) : null;

  @override
  Future<List<ChannelGroup>> groupsOf(String channel) async => const [];

  @override
  JsonMap settingsOf(String channel) => _settings[channel] ?? const {};

  @override
  Future<ChannelView> configure(
    String channel, {
    JsonMap settings = const {},
    Map<String, String?> secrets = const {},
    bool canWait = false,
  }) async {
    _settings[channel] = settings;
    notifyChanged();
    return channels.single;
  }

  @override
  Future<void> setEnabled(String channel, {required bool enabled}) async =>
      isOnline = enabled;

  @override
  Stream<ChannelLinkStep> link(
    String channel,
    LinkRequest request, {
    JsonMap settings = const {},
  }) => Stream.value(
    const ChannelLinked(accountId: '34600000000', accountName: '+34600000000'),
  );

  @override
  final List<SenderRequest> requests = [];

  /// Decisions so far, by request id.
  final Map<String, bool> decisions = {};

  @override
  Future<void> decide(
    String requestId, {
    required bool allow,
    bool? isOwner,
  }) async {
    decisions[requestId] = allow;
    requests.removeWhere((request) => request.id == requestId);
    notifyChanged();
  }
}
