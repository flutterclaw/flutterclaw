import 'package:fc_core/fc_core.dart';
import 'package:fc_runtime/fc_runtime.dart';

import 'channel_adapter.dart';

/// A channel that is connected by confirming it in another app, instead of with
/// a token.
///
/// Its required field `account` is written when the link is made and nobody types
/// it. So the channel counts as set up exactly while there is an account.
abstract interface class LinkedChannelKind implements ChannelKind {
  /// The field that names the linked account.
  static const String accountKey = 'account';

  /// Links an account. Ends with a [ChannelLinked] or a [ChannelProblem], and
  /// gives up the link that exists before. Whoever stops listening gives up, and
  /// nothing is left behind.
  Stream<ChannelLinkStep> link(LinkRequest request, ChannelSetup setup);

  /// What to store once [linked] is known: the fields, and who may write.
  /// [before] is what was stored until now, and [wanted] what the owner chose
  /// for this link.
  JsonMap settingsAfterLink(
    ChannelLinked linked, {
    required JsonMap before,
    required JsonMap wanted,
  });

  /// Who writes in the chat of the account with itself, when [settings] say that
  /// the owner uses this account to write to people. Null for an account of the
  /// agent.
  String? ownersIdIn(JsonMap settings);

  /// The ids under which the account of [settings] itself writes.
  Set<String> ownIdsIn(JsonMap settings);

  /// Signs out at the service, if it can be reached before [cancel] fires, and
  /// forgets the keys in any case.
  Future<void> unlink(ChannelSetup setup, CancelToken cancel);

  /// Closes what the adapters of this kind share.
  Future<void> close();
}
