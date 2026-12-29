import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/who_is_you.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// Somebody with what can be done, behind a button, a swipe and a long press.
/// The last action removes.
class PersonRow extends StatelessWidget {
  const PersonRow({
    required this.channel,
    required this.id,
    required this.actions,
    super.key,
  });

  final ChannelView channel;
  final String id;
  final List<FcAction> actions;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final called = channel.names[id];
    final name = words.channelName(called, id);
    return FcSwipe(
      trailing: [actions.last],
      child: FcRow(
        icon: FcIcon.profile,
        title: name ?? words.channelId(id),
        subtitle: name == null ? null : words.channelId(id),
        menu: actions,
        trailing: FcIconButton(
          icon: FcIcon.more,
          quiet: true,
          label: words.channelsMoreOf(words.channelPerson(called, id)),
          menu: actions,
          onPressed: null,
        ),
      ),
    );
  }
}
