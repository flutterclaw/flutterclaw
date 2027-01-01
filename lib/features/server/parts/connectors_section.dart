import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/navigation/app_navigator.dart';
import '../../../app/parts/mark.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../../services/service_words.dart';
import '../../services/services_page.dart';

/// Wanted by most people, and connected with an account they have.
const List<String> _offered = ['notion', 'todoist', 'canva'];

/// The apps and services the agents work in, how each of them is, and the way to
/// all that can be connected. Until there is one, a few are offered right here.
class ConnectConnectors extends ConsumerWidget {
  const ConnectConnectors({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final all = ref.watch(thisPhoneProvider).services.all.watch(context);
    bool isWrong(McpServer service) => switch (serviceTone(service)) {
      FcTone.danger || FcTone.needsYou => true,
      _ => false,
    };
    return FcSection(
      header: words.servicesTitle,
      footer: all.isEmpty ? words.connectorWhy : null,
      children: [
        // What is broken stands on top. Its page says why, and what helps.
        for (final service in all)
          if (isWrong(service)) ServiceRow(service),
        for (final service in all)
          if (!isWrong(service)) ServiceRow(service),
        if (all.isEmpty)
          for (final id in _offered) ConnectorRow(Connector.find(id)!),
        FcRow(
          leading: Mark.icon(all.isEmpty ? FcIcon.more : FcIcon.add),
          title: all.isEmpty ? words.connectorAll : words.connectorMore,
          subtitle: words.connectorAllWhy(
            words.row([
              for (final id in ['github', 'evernote', 'paypal'])
                Connector.find(id)!.title,
            ]),
          ),
          selected: context.showsBeside(const ServicesSpot()),
          onTap: () => context.open(const ServicesSpot()),
        ),
      ],
    );
  }
}
