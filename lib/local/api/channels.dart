import 'package:fc_channels/fc_channels.dart' show ChannelField;
import 'package:fc_client/fc_client.dart' show Live, Trouble;
import 'package:fc_runtime/fc_runtime.dart'
    show
        ChannelFault,
        ChannelGroup,
        ChannelLinkStep,
        ChannelView,
        LinkRequest,
        SenderRequest;

export 'package:fc_channels/fc_channels.dart'
    show ChannelField, OwnerLink, StrangerBrake;
export 'package:fc_runtime/fc_runtime.dart'
    show
        ChannelFault,
        ChannelGroup,
        ChannelLinkStep,
        ChannelLinked,
        ChannelView,
        LinkByCode,
        LinkByQr,
        LinkConfirming,
        LinkRequest,
        SenderRequest,
        ShowLinkCode,
        ShowLinkQr;

/// Messengers that send only to a connection that is open. The others keep what
/// arrives until somebody asks for it.
const Set<String> messengersOnSockets = {
  'discord',
  'slack',
  'signal',
  'whatsapp',
};

extension BrokenChannel on ChannelView {
  /// It was set up, and nobody gets an answer until the owner does something.
  bool get isBroken => isConfigured && needsOwner;
}

/// The messengers through which people reach the agents of this phone.
abstract interface class Channels {
  /// All that this version supports, connected or not.
  Live<List<ChannelView>> get all;

  /// People and groups who wrote for the first time and wait for the owner.
  Live<List<SenderRequest>> get requests;

  /// The number of the link of WhatsApp that version 1 made, while the owner can
  /// still choose to go on with it. That is on a phone that had moved in before
  /// the app could take it over; every other one does it by itself.
  Live<String?> get oldWhatsApp;

  /// Sets WhatsApp up with that link.
  Future<void> takeOverOldWhatsApp();

  /// It is not offered again.
  Future<void> declineOldWhatsApp();

  /// What a messenger needs to be connected, in the order of the form.
  List<ChannelField> fieldsOf(String channelId);

  /// Without secrets.
  Future<Map<String, Object?>> settingsOf(String channelId);

  /// Checks [settings] and [secrets] with the messenger, keeps them and
  /// connects. What is not mentioned stays as it is. When they are not taken,
  /// the [ChannelTrouble.channelFault] of the trouble says why.
  ///
  /// With [canWait] they are also kept when the messenger could not be reached.
  /// The phone then goes on trying by itself.
  Future<ChannelView> save(
    String channelId, {
    Map<String, Object?> settings = const {},
    Map<String, String?> secrets = const {},
    bool canWait = false,
  });

  /// The groups that the account of a messenger is in, where
  /// [ChannelView.listsGroups].
  Future<List<ChannelGroup>> groupsOf(String channelId);

  /// Links this phone to an account of a messenger that is confirmed in its own
  /// app, and connects. Ends with a [ChannelLinked], or with a [Trouble] like
  /// that of [save]. Whoever stops listening gives up.
  Stream<ChannelLinkStep> link(
    String channelId,
    LinkRequest request, {
    Map<String, Object?> settings = const {},
  });

  Future<void> setEnabled(String channelId, {required bool enabled});

  /// Forgets settings, secrets and who may write, and ends a link.
  Future<void> remove(String channelId);

  /// A code for a link to the bot of a messenger: whoever begins the chat with that
  /// link becomes an owner. It is good for one person and for
  /// [OwnerLink.lasts]. Ask for
  /// it only after the user has shown that it is them, put it into nothing but the
  /// link, and never show or log it.
  Future<String> ownerCode(String channelId);

  /// As `ChannelHub.decide`. Ask with [isOwner] only after the user has shown
  /// that it is them.
  Future<void> decide(String requestId, {required bool allow, bool? isOwner});
}

extension ChannelTrouble on Trouble {
  /// What is wrong with the settings of a messenger, if this is about one.
  /// `reasonDetails` has what `ChannelView.faultDetails` would have.
  ChannelFault? get channelFault => ChannelFault.values.asNameMap()[reason];
}
