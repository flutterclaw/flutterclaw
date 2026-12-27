import 'package:fc_client/fc_client.dart';

import '../../../app/navigation/place.dart';

/// Whether the user looks at the page of [chat] that stands at [standing], as
/// long as the app itself is on the screen.
bool isLookedAt(ChatRef chat, Standing standing, Place place) {
  final spots = switch (standing) {
    Standing(:final cover?) when cover == place.covers.length - 1 =>
      place.covers[cover].trail,
    Standing(:final destination?)
        when place.covers.isEmpty && destination == place.destination =>
      place.trailOf(destination),
    _ => const <Spot>[],
  };
  return switch (spots) {
    [..., ChatSpot(chat: final open)] ||
    // Details about the chat are part of it, next to it or above it.
    [..., ChatSpot(chat: final open), ChatDetailsSpot()] => open == chat,
    _ => false,
  };
}
