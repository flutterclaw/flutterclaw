import 'package:meta/meta.dart';

import 'client.dart';

/// How the owner confirms the link in WhatsApp.
@immutable
sealed class WaLinkWay {
  const WaLinkWay();
}

/// They type a code, which works on the phone in their hand.
final class WaLinkByCode extends WaLinkWay {
  const WaLinkByCode(this.number);

  /// The number of the account, with the country code. Everything but digits is
  /// ignored.
  final String number;
}

/// They scan a picture with another phone.
final class WaLinkByQr extends WaLinkWay {
  const WaLinkByQr();
}

@immutable
sealed class WaLinkStep {
  const WaLinkStep();
}

/// Show this code of eight characters.
final class WaShowCode extends WaLinkStep {
  const WaShowCode(this.code);

  final String code;
}

/// Show [text] as a QR code. Another one follows [until], or the link expires.
final class WaShowQr extends WaLinkStep {
  const WaShowQr(this.text, this.until);

  final String text;
  final DateTime until;
}

/// The owner confirmed, and the devices exchange their keys.
final class WaLinking extends WaLinkStep {
  const WaLinking();
}

final class WaLinked extends WaLinkStep {
  const WaLinked(this.account);

  final WaAccount account;
}
