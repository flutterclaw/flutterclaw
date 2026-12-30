import 'package:fc_client/fc_client.dart' show Live;
import 'package:fc_llm/fc_llm.dart' show MediaTask;

export 'package:fc_llm/fc_llm.dart' show MediaTask;

/// Which account writes down voice notes and makes pictures for the agents of
/// this phone, whose own models often can do neither.
abstract interface class MediaWork {
  Live<MediaSetup> of(MediaTask task);

  Future<void> choose(MediaTask task, MediaChoice choice);
}

/// Who does it: one of the constants, or the account with this [id].
extension type const MediaChoice(String id) {
  /// The first of [MediaSetup.providers], and the next one when it fails.
  static const MediaChoice automatic = MediaChoice('auto');

  /// Only the recognition of the phone itself, for voice notes.
  static const MediaChoice thisPhone = MediaChoice('local');
  static const MediaChoice never = MediaChoice('off');
}

final class MediaSetup {
  const MediaSetup({
    this.chosen = MediaChoice.automatic,
    this.providers = const [],
    this.servers = const [],
    this.hasPhone = false,
  });

  final MediaChoice chosen;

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
      other.providers.join(' ') == providers.join(' ') &&
      other.servers.join(' ') == servers.join(' ') &&
      other.hasPhone == hasPhone;

  @override
  int get hashCode =>
      Object.hash(chosen, providers.join(' '), servers.join(' '), hasPhone);
}
