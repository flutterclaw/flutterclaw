import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_llm/fc_llm.dart' show MediaTask;

export 'package:fc_llm/fc_llm.dart' show MediaTask;

/// Which account writes down voice notes and makes pictures for the agents of
/// this phone, whose own models often can do neither.
abstract interface class MediaWork {
  Live<MediaSetup> of(MediaTask task);

  /// With [model], the account of [choice] uses that one. Without it, it uses the
  /// one it had, or its best.
  Future<void> choose(MediaTask task, MediaChoice choice, {String? model});
}

/// Who does it: one of the constants, or the account with this [id].
extension type const MediaChoice(String id) {
  /// The first of [MediaSetup.providers], and the next one when it fails.
  static const MediaChoice automatic = MediaChoice('auto');

  /// Only the recognition of the phone itself, for voice notes.
  static const MediaChoice thisPhone = MediaChoice('local');
  static const MediaChoice never = MediaChoice('off');
}

/// One model of a connected account that can do the work.
final class MediaOffer {
  const MediaOffer({
    required this.provider,
    required this.id,
    required this.name,
    this.perImage,
  });

  /// Id of the account.
  final String provider;

  /// As the account wants it back.
  final String id;

  /// For people, such as "GPT Image 2.6 Flare".
  final String name;

  /// Dollars for one picture. Null when nobody says it.
  final double? perImage;

  @override
  bool operator ==(Object other) =>
      other is MediaOffer &&
      other.provider == provider &&
      other.id == id &&
      other.name == name &&
      other.perImage == perImage;

  @override
  int get hashCode => Object.hash(provider, id, name, perImage);
}

final class MediaSetup {
  const MediaSetup({
    this.chosen = MediaChoice.automatic,
    this.offers = const [],
    this.inUse,
    this.providers = const [],
    this.servers = const [],
    this.hasPhone = false,
  });

  final MediaChoice chosen;

  /// The models of all connected accounts, account after account, the best of
  /// each first.
  final List<MediaOffer> offers;

  /// The one that does it now. Null when none can, or when nobody knows whether
  /// it can.
  final MediaOffer? inUse;

  /// The models of the account with [id].
  List<MediaOffer> offersOf(String id) => [
    for (final offer in offers)
      if (offer.provider == id) offer,
  ];

  /// Ids of the connected accounts that can do it, in the order in which they
  /// are tried.
  final List<String> providers;

  /// Ids of the user's own servers that are tried after [providers]. Nobody knows
  /// whether they can do it.
  final List<String> servers;

  /// Whether the phone may be able to do it without a company. Its recognition
  /// can still lack the language or the permission for the microphone.
  final bool hasPhone;

  /// Whether nobody but the phone itself is known to do it.
  bool get isByPhone =>
      hasPhone &&
      (chosen == MediaChoice.thisPhone ||
          chosen == MediaChoice.automatic && providers.isEmpty);

  /// The account that gets the work first, if there is one.
  String? get first => chosen == MediaChoice.automatic
      ? providers.firstOrNull
      : providers.where((id) => id == chosen.id).firstOrNull;

  @override
  bool operator ==(Object other) =>
      other is MediaSetup &&
      other.chosen == chosen &&
      other.inUse == inUse &&
      _isSame(other.offers, offers) &&
      other.providers.join(' ') == providers.join(' ') &&
      other.servers.join(' ') == servers.join(' ') &&
      other.hasPhone == hasPhone;

  static bool _isSame(List<MediaOffer> a, List<MediaOffer> b) =>
      a.length == b.length &&
      a.indexed.every((offer) => offer.$2 == b[offer.$1]);

  @override
  int get hashCode => Object.hash(
    chosen,
    inUse,
    Object.hashAll(offers),
    providers.join(' '),
    servers.join(' '),
    hasPhone,
  );
}
