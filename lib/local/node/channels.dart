import 'package:fc_channels/fc_channels.dart';
import 'package:fc_daemon/fc_daemon.dart';
import 'package:fc_runtime/fc_runtime.dart';

import '../api/channels.dart';
import '../this_phone.dart' show Live, Trouble, TroubleKind;
import 'node_link.dart';
import 'trouble_of.dart';

/// The messengers through which people reach the agents.
final class NodeChannels implements Channels {
  NodeChannels(this._link);

  final NodeLink _link;

  late final Mirror<List<ChannelView>> _all = Mirror(const [], _channelsOf);
  late final Mirror<List<SenderRequest>> _requests = Mirror(
    const [],
    _requestsOf,
  );
  late final Mirror<String?> _oldWhatsApp = Mirror(null, _offerOf);

  List<Mirror<Object?>> get mirrors => [_all, _requests, _oldWhatsApp];

  static Stream<String?> _offerOf(LocalNode node) =>
      mirrored(() => node.version1WhatsApp?.offer, [
        node.channels.changes,
        catalogChanges(node, const {Catalog.channels, Catalog.config}),
        ?node.version1WhatsApp?.changes,
      ]);

  /// The same as those of `LocalNode`. Their forms are needed before the agent
  /// has started.
  static final List<ChannelKind> _kinds = [
    WhatsAppChannel(),
    const TelegramChannel(),
    const SignalChannel(),
    const DiscordChannel(),
    const SlackChannel(),
  ];

  static Stream<List<ChannelView>> _channelsOf(LocalNode node) =>
      mirrored(() => List.unmodifiable(node.channels.channels.map(_shown)), [
        node.channels.changes,
        catalogChanges(node, const {Catalog.channels, Catalog.config}),
      ]);

  /// Those of a messenger that was removed would come to nothing.
  static Stream<List<SenderRequest>> _requestsOf(LocalNode node) => mirrored(
    () {
      final connected = {
        for (final channel in node.channels.channels)
          if (channel.isConfigured) channel.id,
      };
      return List.unmodifiable(
        node.channels.requests.where(
          (request) => connected.contains(request.channel),
        ),
      );
    },
    [
      node.channels.changes,
      catalogChanges(node, const {Catalog.channels, Catalog.config}),
    ],
  );

  static ChannelView _shown(ChannelView view) => view.isConfigured
      ? view
      : ChannelView(
          id: view.id,
          name: view.name,
          isConfigured: false,
          isEnabled: view.isEnabled,
          state: view.state,
          detail: view.detail,
          fault: view.fault,
          faultDetails: view.faultDetails,
        );

  @override
  Live<List<ChannelView>> get all => _all.live;

  @override
  Live<List<SenderRequest>> get requests => _requests.live;

  @override
  Live<String?> get oldWhatsApp => _oldWhatsApp.live;

  @override
  Future<void> takeOverOldWhatsApp() => _link.change(_takeOver);

  static Future<void> _takeOver(LocalNode node) async {
    try {
      await node.version1WhatsApp?.accept();
    } on RuntimeRefusal catch (refusal) {
      throw _saidByMessenger(refusal);
    }
  }

  @override
  Future<void> declineOldWhatsApp() => _link.change(_decline);

  static void _decline(LocalNode node) => node.version1WhatsApp?.decline();

  @override
  List<ChannelField> fieldsOf(String channelId) => _kindOf(channelId).fields;

  static ChannelKind _kindOf(String channelId) =>
      _kinds.where((kind) => kind.id == channelId).firstOrNull ??
      (throw Trouble(
        TroubleKind.notFound,
        detail: 'There is no channel "$channelId".',
      ));

  @override
  Future<Map<String, Object?>> settingsOf(String channelId) =>
      _link.read((node) => node.channels.settingsOf(channelId));

  @override
  Future<ChannelView> save(
    String channelId, {
    Map<String, Object?> settings = const {},
    Map<String, String?> secrets = const {},
    bool canWait = false,
  }) => _link.change(
    (node) => _configure(node, channelId, settings, secrets, canWait: canWait),
  );

  static Future<ChannelView> _configure(
    LocalNode node,
    String channelId,
    Map<String, Object?> settings,
    Map<String, String?> secrets, {
    required bool canWait,
  }) async {
    try {
      return await node.channels.configure(
        channelId,
        settings: settings,
        secrets: secrets,
        canWait: canWait,
      );
    } on RuntimeRefusal catch (refusal) {
      throw _saidByMessenger(refusal);
    }
  }

  @override
  Future<List<ChannelGroup>> groupsOf(String channelId) =>
      _link.read((node) => _groupsOf(node, channelId));

  static Future<List<ChannelGroup>> _groupsOf(
    LocalNode node,
    String channelId,
  ) async {
    try {
      return await node.channels.groupsOf(channelId);
    } on RuntimeRefusal catch (refusal) {
      throw _saidByMessenger(refusal);
    }
  }

  /// Without a field it is what the messenger itself said.
  static Exception _saidByMessenger(RuntimeRefusal refusal) =>
      refusal.reason == RefusalReason.invalidParams && refusal.field == null
      ? refused(refusal, TroubleKind.rejected)
      : refusal;

  @override
  Stream<ChannelLinkStep> link(
    String channelId,
    LinkRequest request, {
    Map<String, Object?> settings = const {},
  }) => _link.watch(_linking(channelId, request, settings));

  static Stream<ChannelLinkStep> Function(LocalNode node) _linking(
    String channelId,
    LinkRequest request,
    Map<String, Object?> settings,
  ) =>
      (node) => node.channels
          .link(channelId, request, settings: settings)
          .handleError(
            (Object error) => throw _saidByMessenger(error as RuntimeRefusal),
            test: (error) => error is RuntimeRefusal,
          );

  @override
  Future<void> setEnabled(String channelId, {required bool enabled}) => _link
      .change((node) => node.channels.setEnabled(channelId, enabled: enabled));

  @override
  Future<void> remove(String channelId) {
    final fields = fieldsOf(channelId);
    return _link.change(
      _removal(
        channelId,
        settings: {
          for (final field in fields)
            if (!field.isSecret) field.key: null,
        },
        secrets: {
          for (final field in fields)
            if (field.isSecret) field.key: null,
        },
      ),
    );
  }

  static Future<void> Function(LocalNode node) _removal(
    String channelId, {
    required Map<String, Object?> settings,
    required Map<String, String?> secrets,
  }) => (node) async {
    await node.channels.configure(
      channelId,
      settings: {
        // Also what a file or a client has set, such as who may write.
        for (final key in node.channels.settingsOf(channelId).keys) key: null,
        ...settings,
      },
      secrets: secrets,
    );
    // The id of the account stays: with it the channel sees that somebody else
    // signs in later, and forgets what it remembered of this one.
    node.runtime.storage
      ..write('channels.$channelId.account_name', null)
      ..write('channels.$channelId.requests', null);
  };

  @override
  Future<String> ownerCode(String channelId) =>
      _link.change((node) => node.channels.makeOwnerCode(channelId));

  @override
  Future<void> decide(String requestId, {required bool allow, bool? isOwner}) =>
      _link.change(
        (node) =>
            node.channels.decide(requestId, allow: allow, isOwner: isOwner),
      );
}
