import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../app/navigation/app_navigator.dart';
import '../../app/parts/attempt.dart';
import '../../app/parts/owner.dart';
import '../../app/parts/steps.dart';
import '../../app/services/app_services.dart';
import '../../app/state/live_watch.dart';
import '../../local/this_phone.dart';
import '../../words/words.dart';
import '../this_phone/reach.dart';
import 'delivery.dart';
import 'schedule/trigger_draft.dart';
import 'schedule_words.dart';
import 'trigger_words.dart';

/// What a routine waits for, what came of it, and what keeps it from noticing.
class TriggerSection extends ConsumerStatefulWidget {
  const TriggerSection({
    required this.routine,
    required this.trigger,
    required this.isOnPhone,
    super.key,
  });

  final Routine routine;
  final RoutineTrigger trigger;

  /// Whether it belongs to this phone, so that something can be done here.
  final bool isOnPhone;

  @override
  ConsumerState<TriggerSection> createState() => _TriggerSectionState();
}

class _TriggerSectionState extends ConsumerState<TriggerSection> with Acting {
  RoutineTrigger get _trigger => widget.trigger;

  Future<void> _newKey({required bool replaces}) async {
    final words = context.words;
    if (replaces) {
      final isSure = await showFcConfirm(
        context,
        title: words.routinesKeyAsk,
        message: words.routinesKeyWhy,
        confirm: words.routinesKeyNew,
      );
      if (!isSure || !mounted) return;
    }
    String? key;
    await act(key: 'key', () async {
      if (!await isOwner(context, ref, reason: words.appOwnerKey)) return;
      key = await ref
          .read(thisPhoneProvider)
          .triggers
          .newKey(widget.routine.id);
    });
    final made = key;
    if (made == null || !mounted) return;
    await showFcSheet<void>(
      context,
      title: words.routinesKeyNew,
      scrolls: false,
      builder: (context) => Padding(
        padding: const EdgeInsets.fromLTRB(
          FcSpace.x5,
          FcSpace.x2,
          FcSpace.x5,
          FcSpace.x6,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          spacing: FcSpace.x3,
          children: [
            CopyLine(
              'Authorization: Bearer $made',
              label: words.routinesKeyLine,
              isSecret: true,
            ),
            FcBanner(tone: FcTone.info, text: words.phoneKeyOnce),
          ],
        ),
      ),
    );
  }

  /// What the system still asks is asked again; the rest is in its settings.
  Future<void> _allowPlaces() => act(key: 'places', () async {
    final places = ref.read(thisPhoneProvider).triggers.places;
    if (await places.ask() == PlaceAccess.granted || !mounted) return;
    await ref.read(outsideProvider).openSystemSettings();
  });

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final when = When.of(context);
    final news = widget.routine.triggerNews;
    final margin = FcWidth.of(context).margin;
    final places = ref.watch(thisPhoneProvider).triggers.places.access;
    final needsPlaces =
        widget.isOnPhone &&
        _trigger is PlaceCrosses &&
        places.watch(context) == PlaceAccess.denied;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (needsPlaces || news?.problem != null)
          Padding(
            padding: EdgeInsets.fromLTRB(margin, FcSpace.x3, margin, 0),
            child: FcBanner(
              tone: FcTone.danger,
              text: needsPlaces ? words.routinesPlaceDenied : news!.problem!,
              action: needsPlaces ? words.routinesPlaceAllow : null,
              onAction: needsPlaces && !isBusy('places') ? _allowPlaces : null,
            ),
          ),
        FcSection(
          header: words.routinesWaitsFor,
          children: [
            ..._about(words),
            if (news?.lookedAt case final at?)
              FcRow(title: words.routinesLookedAt, value: when.full(at)),
            if (news?.changedAt case final at?)
              FcRow(title: words.routinesHappenedAt, value: when.full(at)),
          ],
        ),
        if (_trigger is WebhookCalls && widget.isOnPhone)
          ..._webhook(context, news?.hasKey ?? false),
      ],
    );
  }

  List<Widget> _about(Words words) => switch (_trigger) {
    PageChanges(:final url, :final every, :final text) => [
      FcRow(icon: FcIcon.web, title: words.routinesPage, subtitle: url),
      if (text != null) _only(words, text),
      FcRow(title: words.routinesLooks, value: words.everyInterval(every)),
    ],
    FileChanges(:final path, :final every, :final text) => [
      FcRow(icon: FcIcon.document, title: words.routinesFile, subtitle: path),
      if (text != null) _only(words, text),
      FcRow(title: words.routinesLooks, value: words.everyInterval(every)),
    ],
    MailComes(:final account, :final from, :final every, :final text) => [
      FcRow(
        icon: FcIcon.mail,
        title: words.routinesKindMail,
        subtitle: account,
      ),
      if (from != null) FcRow(title: words.routinesMailFrom, value: from),
      if (text != null) FcRow(title: words.routinesMailSubject, value: text),
      FcRow(title: words.routinesLooks, value: words.everyInterval(every)),
    ],
    MessageComes(:final channel, :final chat, :final text) => [
      FcRow(
        icon: FcIcon.message,
        title: words.routinesMessenger,
        value: channel == null
            ? words.routinesAnyMessenger
            : words.messenger(channel),
      ),
      if (chat != null) FcRow(title: words.routinesOnlyChat, value: chat),
      if (text != null) _only(words, text),
    ],
    PlaceCrosses(
      :final name,
      :final latitude,
      :final longitude,
      :final radius,
    ) =>
      [
        FcRow(
          icon: FcIcon.location,
          title: name.isEmpty ? words.routinesWhere : name,
          // Two numbers with a comma would change places in Arabic.
          subtitle:
              '\u2066${TriggerDraft.positionText(latitude, longitude)}\u2069',
          value: words.distance(radius),
        ),
      ],
    ChargingBegins() => [
      FcRow(icon: FcIcon.battery, title: words.routinesOnCharger),
    ],
    WebhookCalls() => [
      FcRow(icon: FcIcon.connection, title: words.routinesOnWebhook),
    ],
    RoutineEnds(:final routineId, :final name) => [
      FcRow(
        icon: FcIcon.routines,
        title: name ?? words.routinesOnAfterAnother,
        onTap: name == null
            ? null
            : () => context.open(
                RoutineSpot(widget.routine.machineId, routineId),
              ),
      ),
    ],
  };

  static Widget _only(Words words, String text) =>
      FcRow(title: words.routinesOnlyWith, value: text);

  /// The address and the key that a program needs.
  List<Widget> _webhook(BuildContext context, bool hasKey) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final reach = Reach(phone.connections.status.watch(context));
    phone.settings.all.watch(context);
    final isOn = phone.settings['gateway.peer_api'] == true;
    final address = reach.addressFor(
      GatewayPort.apiServer,
      path: '/v1/hooks/${widget.routine.id}',
    );
    return [
      FcSection(
        header: words.routinesHookHeader,
        footer: address == null
            ? words.routinesHookClosed
            : words.routinesHookHow,
        children: [
          FcSwitchRow(
            title: words.routinesHookSwitch,
            value: isOn,
            busy: isBusy('switch'),
            onChanged: (value) => act(
              key: 'switch',
              () => phone.settings.set('gateway.peer_api', value),
            ),
          ),
          if (address != null)
            FcRow(
              title: words.routinesHookAddress,
              subtitle: address,
              trailing: FcIconButton(
                icon: FcIcon.copy,
                label: words.machinesCopyWhat(words.routinesHookAddress),
                quiet: true,
                onPressed: () => copyText(context, address),
              ),
            )
          else if (isOn)
            FcRow(
              icon: FcIcon.connection,
              title: words.routinesHookOpen,
              onTap: () => context.open(const ConnectionsSpot()),
            ),
          FcButtonRow(
            label: hasKey ? words.routinesKeyNew : words.routinesKeyMake,
            icon: FcIcon.key,
            busy: isBusy('key'),
            onPressed: isBusy('key') ? null : () => _newKey(replaces: hasKey),
          ),
        ],
      ),
    ];
  }
}
