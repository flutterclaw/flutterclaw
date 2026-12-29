import '../../app/navigation/place.dart';

/// Where a link leads.
///
/// Anybody can write one, on a web page or in a mail. It opens a page and never
/// does anything there: no message is sent, nothing is allowed, no microphone is
/// switched on.
sealed class LinkGoal {
  const LinkGoal();
}

/// Not for the router, such as the answer to a question of another part.
final class NoGoal extends LinkGoal {
  const NoGoal();
}

/// A page of the app.
final class PlaceGoal extends LinkGoal {
  const PlaceGoal(this.place);

  final Place place;
}

/// The page that connects a machine, filled in. The user goes on from there.
final class MachineGoal extends LinkGoal {
  const MachineGoal(this.input);

  /// May have a key in it.
  final String input;
}

/// Longer ones are no links to this app.
const int _longest = 8192;

/// Reads `flutterclaw://inbox`, `flutterclaw:///chats/…` as `Place.toUri` writes
/// it, `flutterclaw://connect?to=<address or code>` and `oc-pair://<code>`.
LinkGoal readLink(String text) {
  final link = text.trim();
  if (link.length > _longest) return const NoGoal();
  final uri = Uri.tryParse(link);
  if (uri == null) return const NoGoal();
  try {
    return switch (uri.scheme) {
      'oc-pair' => MachineGoal(link),
      'flutterclaw' => _ofApp(uri),
      _ => const NoGoal(),
    };
    // Letters that are none are only found when they are read.
  } on FormatException {
    return const NoGoal();
    // ignore: avoid_catching_errors, the only sign of a bad percent sign.
  } on ArgumentError {
    return const NoGoal();
  }
}

LinkGoal _ofApp(Uri uri) {
  switch (uri.host) {
    // For the part that has asked.
    case 'shortcut-result' || 'callback':
      return const NoGoal();
    case 'connect' || 'pair':
      final parameters = uri.queryParameters;
      final input = parameters['to'] ?? parameters['code'];
      return input == null || input.trim().isEmpty
          ? const NoGoal()
          : MachineGoal(input.trim());
  }
  final place = Place.fromUri(
    Uri(path: '/${uri.host}${uri.path}', query: uri.query),
  );
  return PlaceGoal(_harmless(place));
}

/// Without covers that begin something as soon as they are there.
Place _harmless(Place place) => Place(
  destination: place.destination,
  trails: place.trails,
  covers: [
    for (final cover in place.covers)
      if (_isHarmless(cover)) cover,
  ],
);

bool _isHarmless(Cover cover) => switch (cover) {
  // Listens, looks around, signs in, or keeps the screen on.
  TalkCover() ||
  AddMachineCover() ||
  MoveMachineCover() ||
  SignInAgainCover() ||
  ServerModeCover() => false,
  // Only the app knows when it is time for it.
  WelcomeCover() => false,
  _ => true,
};
