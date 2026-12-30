import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../services/app_services.dart';
import 'attempt.dart';
import 'owner.dart';

/// What people and groups of a messenger are called.
extension ChannelPeople on Words {
  /// Who has the [id] that decides about their rights. Anybody can take any
  /// name, so the id stands next to it.
  String channelPerson(String? name, String id) {
    final called = revealed(name?.trim() ?? '');
    return called.isEmpty || called == revealed(id)
        ? revealed(id)
        : channelsNamed(called, revealed(id));
  }

  /// What somebody calls themselves, or a group, as far as it is known. Each name
  /// keeps its own direction.
  String? channelName(String? name, String id) {
    final called = revealed(name?.trim() ?? '');
    return called.isEmpty || called == revealed(id)
        ? null
        : '\u2068$called\u2069';
  }

  /// An id such as -100 stays in its order where text runs from the right.
  String channelId(String id) => '\u2068\u200e${revealed(id)}\u2069';
}

/// Whether the account [id] is really the user's own, and it is the user who says
/// so. As an owner it can allow what an agent asks for.
///
/// With the [request] that asks, it also says how to tell that it is theirs.
Future<bool> confirmIsMe(
  BuildContext context,
  WidgetRef ref, {
  required String messenger,
  required String? name,
  required String id,
  SenderRequest? request,
}) async {
  final words = context.words;
  final isSure = await showFcConfirm(
    context,
    title: words.channelsMeTitle,
    message: [
      words.channelsMeText(words.channelPerson(name, id), messenger),
      if (request != null) proofOfMe(context, request),
    ].join('\n\n'),
    confirm: words.channelsMe,
  );
  if (!isSure || !context.mounted) return false;
  return isOwner(context, ref, reason: words.appOwnerAccess);
}

/// What only the user can check: something that is in their own chat and in
/// nobody else's. Names and pictures can be copied.
String proofOfMe(BuildContext context, SenderRequest request) {
  final words = context.words;
  if (!request.isAnswered) return words.channelsMeCode(request.code);
  final sentAt = request.sentAt ?? request.createdAt;
  return words.channelsMeSent(When.of(context).within.full(sentAt));
}

/// Asks which of the people who are [ChannelView.unclaimed] in [channel] is the
/// user. Goes away with the answer, because then nobody is any more.
class WhoIsYou extends ConsumerStatefulWidget {
  const WhoIsYou(this.channel, {super.key});

  final ChannelView channel;

  @override
  ConsumerState<WhoIsYou> createState() => _WhoIsYouState();
}

class _WhoIsYouState extends ConsumerState<WhoIsYou> with Acting {
  Future<void> _ask() async {
    final channel = widget.channel;
    final picked = await showFcSheet<({String? id})>(
      context,
      title: context.words.channelsWhich,
      builder: (_) => _People(channel),
    );
    if (picked == null || !mounted) return;
    final id = picked.id;
    if (id != null &&
        !await confirmIsMe(
          context,
          ref,
          messenger: channel.name,
          name: channel.names[id],
          id: id,
        )) {
      return;
    }
    if (!mounted) return;
    await act(() async {
      final channels = ref.read(thisPhoneProvider).channels;
      // The account of the agent itself can be there already.
      final named = id == null
          ? null
          : (await channels.settingsOf(channel.id))['owners'];
      await channels.save(
        channel.id,
        settings: {
          'owners': [
            if (named is List<Object?>)
              for (final owner in named)
                if ('$owner' != id) '$owner',
            ?id,
          ],
        },
      );
    });
  }

  @override
  Widget build(BuildContext context) => FcRow(
    icon: FcIcon.profile,
    iconTone: FcTone.needsYou,
    title: context.words.channelsWhichOn(widget.channel.name),
    subtitle: context.words.channelsWhichText,
    busy: isBusy(),
    onTap: _ask,
  );
}

class _People extends StatelessWidget {
  const _People(this.channel);

  final ChannelView channel;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final people = channel.unclaimed;
    return CustomScrollView(
      slivers: [
        FcSliverSection(
          itemCount: people.length,
          itemBuilder: (context, index) {
            final id = people[index];
            final name = words.channelName(channel.names[id], id);
            return FcRow(
              icon: FcIcon.profile,
              title: name ?? words.channelId(id),
              subtitle: name == null ? null : words.channelId(id),
              onTap: () => Navigator.pop(context, (id: id)),
            );
          },
        ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcRow(
                title: words.channelsWhichNone,
                subtitle: words.channelsWhichNoneText(channel.name),
                onTap: () => Navigator.pop(context, (id: null)),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}
