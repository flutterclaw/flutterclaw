/// Requests that come to this phone from outside: a browser that signs in, an
/// app that wants to be paired, a device that offers its abilities, a person who
/// writes to an agent.
///
/// These cards decide who gets in. Whatever the other side says about itself is
/// shown as a claim and with nothing hidden in it, and each card says what a yes
/// would mean.
library;

export 'helper_card.dart';
export 'pairing_card.dart';
export 'sender_card.dart' show SenderCard;
export 'sign_in_card.dart';
