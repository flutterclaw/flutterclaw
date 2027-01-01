import 'dart:async';

import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/mark.dart';
import '../../app/parts/page_head.dart' show Inset;
import '../../app/parts/phone_gate.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import 'connect_sheet.dart';
import 'connector_words.dart';
import 'service_actions.dart';
import 'service_form.dart';
import 'service_words.dart';

/// The services whose tools the agents can use: those that are connected, and
/// all that can be with one tap. They are MCP servers, which only whoever adds
/// one of their own has to know.
class ServicesPage extends StatelessWidget {
  const ServicesPage({super.key});

  @override
  Widget build(BuildContext context) =>
      PhoneGate(title: context.words.servicesTitle, child: const _Services());
}

class _Services extends ConsumerStatefulWidget {
  const _Services();

  @override
  ConsumerState<_Services> createState() => _ServicesState();
}

class _ServicesState extends ConsumerState<_Services> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  List<String> get _wanted =>
      _query.text.toLowerCase().trim().split(RegExp(r'\s+'));

  bool _fits(List<String> texts) {
    final text = texts.join(' ').toLowerCase();
    return _wanted.every(text.contains);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final all = ref.watch(thisPhoneProvider).services.all.watch(context);
    final isSearching = _query.text.trim().isNotEmpty;
    final connected = [
      for (final service in all)
        if (_fits([words.serviceName(service), service.name])) service,
    ];
    final offered = {
      for (final kind in ConnectorKind.values)
        kind: [
          for (final connector in connectors)
            if (connector.kind == kind &&
                !all.any(connector.isBehind) &&
                _fits([
                  connector.title,
                  connector.about,
                  words.connectorAbout(connector),
                  words.connectorKind(kind),
                ]))
              connector,
        ],
    };
    final here = [
      if (_fits([words.emailTitle, words.connectorMail, 'yahoo hotmail imap']))
        _HereRow(
          icon: FcIcon.mail,
          title: words.emailTitle,
          text: words.connectorMail,
          spot: const EmailSpot(),
        ),
      if (_fits([
        words.connectorCalendar,
        words.connectorCalendarText,
        'google calendar outlook',
      ]))
        _HereRow(
          icon: FcIcon.calendar,
          title: words.connectorCalendar,
          text: words.connectorCalendarText,
          spot: const LendingSpot(),
        ),
      // Who looks for them here means the tab next to it.
      if (isSearching &&
          _fits([
            words.channelsTitle,
            'whatsapp telegram signal discord slack',
          ]))
        _HereRow(
          icon: FcIcon.message,
          title: words.channelsTitle,
          text: words.connectorMessengersText,
          spot: const ChannelsSpot(),
        ),
    ];
    final foundNone =
        connected.isEmpty &&
        here.isEmpty &&
        offered.values.every((found) => found.isEmpty);
    return FcPage(
      title: words.servicesTitle,
      grouped: true,
      search: FcPageSearch(
        controller: _query,
        hint: words.connectorSearch,
        onChanged: (_) => setState(() {}),
      ),
      slivers: [
        if (foundNone)
          SliverToBoxAdapter(
            child: Inset(
              top: FcSpace.x4,
              child: Semantics(
                liveRegion: true,
                child: WholeWords(
                  words.connectorNone,
                  textAlign: TextAlign.center,
                  style: context.type.callout.copyWith(
                    color: context.colors.textSecondary,
                  ),
                ),
              ),
            ),
          ),
        if (connected.isNotEmpty)
          FcSliverSection(
            header: words.connectorConnected,
            itemCount: connected.length,
            itemBuilder: (context, index) => ServiceRow(
              connected[index],
              key: ValueKey(connected[index].name),
            ),
          ),
        for (final MapEntry(key: kind, value: found) in offered.entries)
          if (found.isNotEmpty)
            FcSliverSection(
              header: words.connectorKind(kind),
              itemCount: found.length,
              itemBuilder: (context, index) =>
                  ConnectorRow(found[index], key: ValueKey(found[index].id)),
            ),
        if (here.isNotEmpty)
          SliverToBoxAdapter(
            child: FcSection(header: words.connectorHere, children: here),
          ),
        SliverToBoxAdapter(
          child: FcSection(
            footer: words.servicesText,
            children: [
              if (foundNone) ConnectorRow(Connector.find('zapier')!),
              FcRow(
                leading: const Mark.icon(FcIcon.add),
                title: words.connectorOwn,
                subtitle: words.connectorOwnText,
                onTap: () => unawaited(addService(context)),
              ),
            ],
          ),
        ),
        const SliverSafeArea(top: false, sliver: SliverToBoxAdapter()),
      ],
    );
  }
}

/// A service that is there, and how it is doing.
class ServiceRow extends ConsumerWidget {
  const ServiceRow(this.service, {super.key});

  final McpServer service;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final words = context.words;
    final spot = ServiceSpot(service.name);
    final title = words.serviceName(service);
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

/// One that can be connected.
class ConnectorRow extends ConsumerWidget {
  const ConnectorRow(this.connector, {super.key});

  final Connector connector;

  @override
  Widget build(BuildContext context, WidgetRef ref) => FcRow(
    leading: Mark.letter(name: connector.title),
    title: connector.title,
    subtitle: context.words.connectorAbout(connector),
    onTap: () => unawaited(connectService(context, ref, connector)),
  );
}

/// What people look for among the services, and the phone has by itself.
class _HereRow extends StatelessWidget {
  const _HereRow({
    required this.icon,
    required this.title,
    required this.text,
    required this.spot,
  });

  final FcIcon icon;
  final String title;
  final String text;
  final Spot spot;

  @override
  Widget build(BuildContext context) => FcRow(
    leading: Mark.icon(icon),
    title: title,
    subtitle: text,
    selected: context.showsBeside(spot),
    onTap: () => context.open(spot),
  );
}
