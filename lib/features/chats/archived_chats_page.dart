import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/link_line.dart';
import '../../app/parts/machine_switch.dart';
import '../../app/services/app_services.dart';
import '../../words/words.dart';
import 'chat_choice.dart';
import 'chat_deeds.dart';
import 'chat_feed_view.dart';

/// Chats the user has put away.
class ArchivedChatsPage extends ConsumerWidget {
  const ArchivedChatsPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final machines = MachineSwitch.watch(context, ref);
    return WithFeed(
      about: machines.chosen,
      open: () => const ChatChoice().open(
        ref.read(fleetProvider),
        machines.chosen,
        archived: true,
      ),
      builder: (context, feed) => FcPage(
        title: words.chatsArchived,
        subtitle: machines.subtitle,
        maxWidth: FcSpace.column,
        onRefresh: () => refreshChats(context, feed),
        slivers: [
          SliverToBoxAdapter(child: LinkLine(machines.machines)),
          ChatsSliver(
            feed,
            machines: machines.machines,
            deeds: ChatDeeds(context, ref),
            empty: FcEmpty(
              icon: FcIcon.archive,
              title: words.chatsArchiveEmpty,
              text: words.chatsArchiveEmptyText,
            ),
          ),
        ],
      ),
    );
  }
}
