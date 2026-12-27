import 'package:fc_channels/fc_channels.dart' show ChannelField;
import 'package:fc_client/fc_client.dart' show Live, Trouble;
import 'package:fc_runtime/fc_runtime.dart'
    show ChannelFault, ChannelView, SenderRequest;

export 'package:fc_channels/fc_channels.dart' show ChannelField;
export 'package:fc_runtime/fc_runtime.dart'
    show ChannelFault, ChannelView, SenderRequest;

/// The messengers through which people reach the agents of this phone.
abstract interface class Channels {
  /// All that this version supports, connected or not.
  Live<List<ChannelView>> get all;

  /// People and groups who wrote for the first time and wait for the owner.
  Live<List<SenderRequest>> get requests;

  /// What a messenger needs to be connected, in the order of the form.
  List<ChannelField> fieldsOf(String channelId);

  /// Without secrets.
  Future<Map<String, Object?>> settingsOf(String channelId);

  /// Checks [settings] and [secrets] with the messenger, keeps them and
  /// connects. What is not mentioned stays as it is. When they are not taken,
  /// the [ChannelTrouble.channelFault] of the trouble says why.
  Future<ChannelView> save(
    String channelId, {
    Map<String, Object?> settings = const {},
    Map<String, String?> secrets = const {},
  });

  Future<void> setEnabled(String channelId, {required bool enabled});

  /// Forgets settings, secrets and who may write.
  Future<void> remove(String channelId);

  Future<void> decide(String requestId, {required bool allow});
}

extension ChannelTrouble on Trouble {
  /// What is wrong with the settings of a messenger, if this is about one.
  /// `reasonDetails` has what `ChannelView.faultDetails` would have.
  ChannelFault? get channelFault => ChannelFault.values.asNameMap()[reason];
}
