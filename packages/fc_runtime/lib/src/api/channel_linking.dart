import 'package:meta/meta.dart';

/// How the owner confirms that this phone may use their account of a messenger
/// that has no bots and no tokens.
@immutable
sealed class LinkRequest {
  const LinkRequest();
}

/// They type a code into the app of the messenger, which works on the phone in
/// their hand.
final class LinkByCode extends LinkRequest {
  const LinkByCode(this.number);

  /// The phone number of the account, with the country code.
  final String number;
}

/// They scan a picture with the phone the messenger runs on.
final class LinkByQr extends LinkRequest {
  const LinkByQr();
}

/// What happens until the account is linked.
@immutable
sealed class ChannelLinkStep {
  const ChannelLinkStep();
}

/// Show this code, which has to be typed into the messenger.
final class ShowLinkCode extends ChannelLinkStep {
  const ShowLinkCode(this.code);

  final String code;
}

/// Show [text] as a QR code. Another one follows [until], or the attempt ends.
final class ShowLinkQr extends ChannelLinkStep {
  const ShowLinkQr(this.text, this.until);

  final String text;
  final DateTime until;
}

/// The owner confirmed, and the rest takes a few seconds.
final class LinkConfirming extends ChannelLinkStep {
  const LinkConfirming();
}

/// The last step: the account is linked, and the channel connects.
final class ChannelLinked extends ChannelLinkStep {
  const ChannelLinked({required this.accountId, required this.accountName});

  final String accountId;

  /// Such as `+34600000000`.
  final String accountName;
}
