import 'package:fc_core/fc_core.dart';

/// Whether version 1 answered everybody with this [policy] and [listed] in its
/// settings. An empty list was no list, while one with `*` let nobody in.
bool answeredEverybody(String policy, Set<String> listed) =>
    policy == 'open' || policy == 'allowlist' && listed.isEmpty;

/// Those who wrote to version 1 where it answered everybody.
///
/// Here they would be strangers, the user among them: without their conversation
/// and without what a contact may ask for. So whoever is the only one that ever
/// wrote is let in. Of several nobody can tell which one is the user, so they are
/// offered when the app asks for that.
final class OpenAccess {
  const OpenAccess._({
    this.letIn,
    this.people = const [],
    this.chats = const [],
  });

  /// [chats] are all private chats on [channel], and [known] are the people who
  /// may write anyway.
  factory OpenAccess.of(
    String channel, {
    required Iterable<String> chats,
    required Set<String> known,
  }) {
    // The others number their chats apart from the accounts. Who is in one is
    // known with its next message, and on Discord whether it is private.
    if (!const {'telegram', 'signal', 'whatsapp'}.contains(channel)) {
      return OpenAccess._(chats: [...chats]);
    }
    final people = {...chats}..removeAll(known);
    return known.isEmpty && people.length == 1
        ? OpenAccess._(letIn: people.single)
        : OpenAccess._(people: [...people]);
  }

  final String? letIn;
  final List<String> people;
  final List<String> chats;

  /// The same but for [people], about whom the user has decided.
  OpenAccess without(Set<String> people) => OpenAccess._(
    letIn: people.contains(letIn) ? null : letIn,
    people: [
      for (final person in this.people)
        if (!people.contains(person)) person,
    ],
    chats: chats,
  );

  /// Where the messenger finds the rest, in `state.db`.
  static String keyOf(String channel) => 'app.channels.$channel.old_people';

  /// What to store there. Null when nothing is left to find out.
  String? get text => people.isEmpty && chats.isEmpty
      ? null
      : canonicalJson({'people': people, 'chats': chats});
}
