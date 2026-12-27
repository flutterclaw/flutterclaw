import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'add_service.dart';
import 'service_actions.dart';
import 'service_names.dart';
import 'service_words.dart';

/// Services whose tools the agents can use: MCP servers.
class ServicesPage extends StatelessWidget {
  const ServicesPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.servicesTitle, child: const _Services());
}

class _Services extends ConsumerWidget {
  const _Services();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final services = ref.watch(thisPhoneProvider).services.all.watch(context);
    void add() => unawaited(addService(context));
    if (services.isEmpty) {
      return FcPage(
        title: words.servicesTitle,
        grouped: true,
        slivers: [
          SliverFillRemaining(
            hasScrollBody: false,
            child: Center(
              child: FcEmpty(
                icon: FcIcon.tool,
                title: words.servicesEmpty,
                text: words.servicesEmptyText,
                action: words.servicesAdd,
                onAction: add,
              ),
            ),
          ),
        ],
      );
    }
    return FcPage(
      title: words.servicesTitle,
      subtitle: words.servicesSubtitle,
      grouped: true,
      primaryAction: FcBarItem(
        id: 'add',
        label: words.servicesAdd,
        icon: FcIcon.add,
        onPressed: add,
      ),
      slivers: [
        FcSliverSection(
          footer: words.servicesText,
          itemCount: services.length,
          itemBuilder: (context, index) =>
              _ServiceRow(services[index], key: ValueKey(services[index].name)),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

class _ServiceRow extends ConsumerWidget {
  const _ServiceRow(this.service, {super.key});

  final McpServer service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final spot = ServiceSpot(service.name);
    final title = serviceTitle(service.name);
    final actions = serviceActions(context, ref, service);
    return FcSwipe(
      trailing: [actions.last],
      child: FcRow(
        leading: Mark.letter(name: title),
        title: title,
        subtitle: words.serviceState(service),
        subtitleTone: serviceTone(service),
        selected: context.showsBeside(spot),
        menu: actions,
        onTap: () => context.open(spot),
      ),
    );
  }
}
