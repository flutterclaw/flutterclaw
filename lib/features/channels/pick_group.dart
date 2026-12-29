import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/parts/loaded.dart';
import '../../app/parts/transfer_parts.dart';
import '../../app/parts/who_is_you.dart';
import '../../app/services/app_services.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';

/// Lets the user choose one of the groups that the account of [channel] is in,
/// and returns its id. [known] have been added before.
Future<String?> showPickGroup(
  BuildContext context, {
  required ChannelView channel,
  required String title,
  required Iterable<String> known,
}) => showFcSheet<String>(
  context,
  title: title,
  builder: (_) => _PickGroup(channel, known.toSet()),
);

class _PickGroup extends ConsumerWidget {
  const _PickGroup(this.channel, this.known);

  final ChannelView channel;
  final Set<String> known;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    return Loaded<List<ChannelGroup>>(
      load: () => ref.read(thisPhoneProvider).channels.groupsOf(channel.id),
      builder: (context, all, _) {
        final groups = [
          for (final group in all)
            if (!known.contains(group.id)) group,
        ];
        if (groups.isEmpty) {
          return TransferBody(
            children: [TransferNote(words.channelsNoGroups(channel.name))],
          );
        }
        return FcSection(
          children: [
            for (final group in groups)
              FcRow(
                key: ValueKey(group.id),
                icon: FcIcon.message,
                title:
                    words.channelName(group.title, group.id) ??
                    words.channelId(group.id),
                subtitle: words.channelsGroupSize(group.members),
                onTap: () => Navigator.pop(context, group.id),
              ),
          ],
        );
      },
    );
  }
}
