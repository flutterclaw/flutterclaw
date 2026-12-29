import '../tool_failure.dart';

/// Which message of an account a call means.
///
/// The number of a message is only good together with the "validity" of its
/// folder, and in one account. All of it is in the id the agent gets, so that
/// an old id never means another message.
final class MailId {
  const MailId({
    required this.account,
    required this.folder,
    required this.validity,
    required this.uid,
  });

  final String account;
  final String folder;
  final int validity;
  final int uid;

  static final RegExp _form = RegExp(
    r'^(\d{1,12})-(\d{1,12})@([a-z0-9][a-z0-9_-]{0,63})/(.+)$',
  );

  static MailId parse(String text) {
    final match = _form.firstMatch(text.trim());
    if (match == null) {
      throw ToolFailure(
        '"$text" is not the id of an email. Take the ids from search.',
      );
    }
    return MailId(
      uid: int.parse(match[1]!),
      validity: int.parse(match[2]!),
      account: match[3]!,
      folder: match[4]!,
    );
  }

  /// The messages of one call, which have to be in one folder.
  static List<MailId> parseAll(List<String> texts, {required int max}) {
    if (texts.isEmpty) throw const ToolFailure('The ids are missing.');
    if (texts.length > max) throw ToolFailure('At most $max emails at a time.');
    final ids = texts.toSet().map(parse).toList();
    final first = ids.first;
    if (ids.any((id) => !id.isBeside(first))) {
      throw const ToolFailure(
        'These emails are in different folders. Use one call for each folder.',
      );
    }
    return ids;
  }

  bool isBeside(MailId other) =>
      other.account == account &&
      other.folder == folder &&
      other.validity == validity;

  @override
  String toString() => '$uid-$validity@$account/$folder';
}
