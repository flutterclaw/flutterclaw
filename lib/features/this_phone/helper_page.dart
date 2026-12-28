import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/look/node_offers.dart';
import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/name_in_bar.dart';
import '../../app/parts/page_head.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'parts/helpers_section.dart';

/// One device that lends its abilities to the agents of this phone, and what of
/// them needs a word of the user.
class HelperPage extends ConsumerStatefulWidget {
  const HelperPage({required this.nodeId, super.key});

  final String nodeId;

  @override
  ConsumerState<HelperPage> createState() => _HelperPageState();
}

class _HelperPageState extends ConsumerState<HelperPage>
    with Acting<HelperPage>, NameInBar<HelperPage> {
  Connections get _connections => ref.read(thisPhoneProvider).connections;

  Future<void> _end(NodeSummary helper) async {
    final isGone = await endHelper(context, _connections, helper);
    if (isGone && mounted) context.leave();
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final helper = ref
        .watch(thisPhoneProvider)
        .connections
        .helpers
        .watch(context)
        .where((helper) => helper.nodeId == widget.nodeId)
        .firstOrNull;
    if (helper == null) {
      return FcPage(
        title: words.phoneHelpers,
        grouped: true,
        child: Center(
          child: SingleChildScrollView(
            child: FcEmpty(
              icon: FcIcon.phone,
              title: words.phoneGone,
              text: words.phoneGoneWhy,
            ),
          ),
        ),
      );
    }
    final offers = offersOf(words, helper.commands);
    return FcPage(
      title: inBar(helper.name),
      grouped: true,
      controller: scroll,
      slivers: [
        SliverToBoxAdapter(
          child: PageHead(
            key: headKey,
            nameKey: nameKey,
            icon: FcIcon.phone,
            title: helper.name,
            state: helper.isConnected
                ? words.phoneHelperConnected
                : words.phoneHelperAway,
            tone: helper.isConnected ? FcTone.success : FcTone.neutral,
          ),
        ),
        if (helper.sensitive.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.phoneHelperAllowed,
              footer: words.phoneHelperAllowedWhy,
              children: [
                for (final MapEntry(key: command, value: isAllowed)
                    in helper.sensitive.entries)
                  FcSwitchRow(
                    title: sensitiveCommand(words, command),
                    value: isAllowed,
                    busy: isBusy(command),
                    onChanged: (value) => act(
                      key: command,
                      () => _connections.allowHelper(
                        helper.nodeId,
                        command,
                        isAllowed: value,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        if (offers.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(
              header: words.phoneHelperOffers,
              children: [for (final offer in offers) FcRow(title: offer)],
            ),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            children: [
              FcButtonRow(
                label: words.appRemove,
                icon: FcIcon.delete,
                destructive: true,
                onPressed: () => _end(helper),
              ),
            ],
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: FcSpace.x8)),
      ],
    );
  }
}
