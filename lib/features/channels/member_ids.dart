/// What somebody types to name a person or a group of a messenger, and the id
/// under which its messages arrive. A wrong one would let nobody in, and nobody
/// would say why.
library;

import 'channel_logic.dart' show bareNumber, seen;

/// Whether an id is of a person or of a group.
enum Member { person, group }

final _snowflake = RegExp(r'^\d{17,20}$');
final _uuid = RegExp(r'^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$');

/// The id in [text], which can also be a link that was copied in the messenger.
/// Null when it can be none of [messenger].
String? memberId(String messenger, Member member, String text) {
  final typed = seen(text);
  // Some apps copy a link without its beginning.
  final link = Uri.tryParse(typed.contains('://') ? typed : 'https://$typed');
  final path = typed.contains('/') ? link?.pathSegments : null;
  String? when(bool isRight, String id) => isRight ? id : null;
  switch ((messenger, member)) {
    case ('telegram', Member.person):
      return when(RegExp(r'^[1-9]\d{3,15}$').hasMatch(typed), typed);
    case ('telegram', Member.group):
      // The link of a message in a private group: t.me/c/1234567890/5.
      if (path case ['c', final id, ...] when link!.host == 't.me') {
        return when(RegExp(r'^\d{5,}$').hasMatch(id), '-100$id');
      }
      // A minus of another length comes from a keyboard that makes texts nice.
      final id = typed.replaceFirst(RegExp('^[\u2212\u2013\u2014]'), '-');
      return when(RegExp(r'^-[1-9]\d{4,15}$').hasMatch(id), id);
    case ('discord', Member.person):
      final id = RegExp(r'^<@!?(\d+)>$').firstMatch(typed)?[1] ?? typed;
      return when(_snowflake.hasMatch(id), id);
    case ('discord', Member.group):
      final id = switch (path) {
        ['channels', _, final channel, ...] => channel,
        _ => RegExp(r'^<#(\d+)>$').firstMatch(typed)?[1] ?? typed,
      };
      return when(_snowflake.hasMatch(id), id);
    case ('slack', Member.person):
      final id = switch (path) {
        ['team', final person] => person,
        _ => typed,
      };
      return when(RegExp(r'^[UW][A-Z0-9]{7,14}$').hasMatch(id), id);
    case ('slack', Member.group):
      final id = switch (path) {
        ['archives', final channel, ...] => channel,
        // From the browser.
        ['client', _, final channel, ...] => channel,
        _ => typed,
      };
      return when(RegExp(r'^[CG][A-Z0-9]{7,14}$').hasMatch(id), id);
    case ('signal', Member.person):
      final id = typed.toLowerCase();
      if (_uuid.hasMatch(id)) return id;
      final number = bareNumber(typed);
      return when(RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(number), number);
    case ('signal', Member.group):
      return when(
        RegExp(r'^group\.[A-Za-z0-9+/=_-]{8,}$').hasMatch(typed),
        typed,
      );
    case ('whatsapp', Member.person):
      // The form in which it arrives.
      final number = bareNumber(typed);
      return when(
        RegExp(r'^\+[1-9]\d{6,14}$').hasMatch(number),
        '${number.replaceFirst('+', '')}@s.whatsapp.net',
      );
    case ('whatsapp', Member.group):
      return when(RegExp(r'^[\d-]{10,40}@g\.us$').hasMatch(typed), typed);
    case _:
      return when(typed.isNotEmpty && !typed.contains(RegExp(r'\s')), typed);
  }
}
