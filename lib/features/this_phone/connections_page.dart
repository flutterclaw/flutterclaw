import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/needs_you.dart';
import '../../app/parts/need_card.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../words/words.dart';
import 'guides/guide.dart';
import 'parts/access_list.dart';
import 'parts/address_card.dart';
import 'parts/helpers_section.dart';
import 'parts/phone_state.dart';
import 'parts/reach_section.dart';

/// Who can use the agents of this phone from outside.
class ConnectionsPage extends StatelessWidget {
  const ConnectionsPage({super.key});

  @override
  Widget build(BuildContext context) => FcPage(
    title: context.words.phoneWho,
    grouped: true,
    slivers: const [
      _Requests(),
      SliverToBoxAdapter(child: PhoneObstacle()),
      SliverToBoxAdapter(child: ReachSection()),
      SliverToBoxAdapter(child: PortProblems()),
      SliverToBoxAdapter(child: AddressCard()),
      AccessList(),
      SliverToBoxAdapter(child: _ConnectAnApp()),
      HelpersSection(),
      SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
    ],
  );
}

/// Those who stand at the door, before everything else.
class _Requests extends ConsumerWidget {
  const _Requests();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final needs = [
      for (final need in ref.watch(needsProvider).watch(context))
        if (need is SignInNeed || need is PairingNeed || need is HelperNeed)
          need,
    ];
    return SliverList.builder(
      itemCount: needs.length,
      // A second node around a card would keep its parts from a screen reader as
      // soon as it is taller than the screen, see `CardFrame`.
      addSemanticIndexes: false,
      itemBuilder: (context, index) => Inset(
        key: ValueKey(needs[index].id),
        top: index == 0 ? FcSpace.x4 : FcSpace.x3,
        child: NeedCard(needs[index], index: index + 1, count: needs.length),
      ),
    );
  }
}

class _ConnectAnApp extends StatelessWidget {
  const _ConnectAnApp();

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return FcSection(
      header: words.phoneConnectAn,
      footer: words.phoneConnectAnWhy,
      children: [
        for (final guide in Guide.values)
          FcRow(
            icon: guide.icon,
            title: guide.titleIn(words),
            subtitle: guide.aboutIn(words),
            onTap: () => showGuide(context, guide),
          ),
      ],
    );
  }
}
