import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/attempt.dart';
import '../../../app/parts/owner.dart';
import '../../../app/parts/steps.dart';
import '../../../app/services/app_services.dart';
import '../../../app/state/live_watch.dart';
import '../../../local/this_phone.dart';
import '../../../words/words.dart';
import '../parts/address_card.dart' show PortProblems;
import '../reach.dart';
import 'guide_frame.dart';

/// An agent elsewhere that writes to the agents of this phone.
class AgentGuide extends ConsumerStatefulWidget {
  const AgentGuide({super.key});

  @override
  ConsumerState<AgentGuide> createState() => _AgentGuideState();
}

class _AgentGuideState extends ConsumerState<AgentGuide>
    with Acting<AgentGuide> {
  final TextEditingController _name = TextEditingController();
  AccessKey? _key;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _make() async {
    // A second tap may come before the page has changed.
    if (_key != null) return;
    final connections = ref.read(thisPhoneProvider).connections;
    final name = _name.text.trim();
    if (name.isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final reason = context.words.appOwnerKey;
    await act(() async {
      if (!await isOwner(context, ref, reason: reason)) return;
      final key = await connections.createKey(
        name,
        isForAgent: true,
        canApprove: false,
      );
      if (mounted) setState(() => _key = key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final phone = ref.watch(thisPhoneProvider);
    final reach = Reach(phone.connections.status.watch(context));
    phone.settings.all.watch(context);
    final isOn = phone.settings['gateway.peer_api'] == true;
    final address = reach.addressFor(GatewayPort.apiServer);
    final key = _key;
    return Steps([
      StepItem(
        words.phoneAgentAllow,
        FcSwitchRow(
          title: words.phoneAgentSwitch,
          subtitle: words.phoneAgentSwitchWhy,
          value: isOn,
          busy: isBusy('switch'),
          onChanged: (value) => act(
            key: 'switch',
            () => phone.settings.set('gateway.peer_api', value),
          ),
        ),
      ),
      if (isOn && key == null)
        StepItem(
          words.phoneAgentName,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              FcTextField(
                controller: _name,
                label: words.phoneNameLabel,
                hint: words.phoneAgentHint,
                textCapitalization: TextCapitalization.words,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _make(),
              ),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: FcButton(
                  label: words.phoneMakeKey,
                  busy: isBusy(),
                  onPressed: _name.text.trim().isEmpty ? null : _make,
                ),
              ),
            ],
          ),
        ),
      if (key != null && address != null) ...[
        StepItem(
          words.phoneAgentHermes,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              CopyLine(
                'hermes peer add '
                '${peerNameOf(ref.watch(factsProvider).deviceName)} '
                '--url $address --key ${key.key}',
                isSecret: true,
              ),
              const OnlyOnce(),
            ],
          ),
        ),
        StepItem(
          words.phoneAgentOther,
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: FcSpace.x3,
            children: [
              CopyLine(
                reach.addressFor(GatewayPort.apiServer, path: '/mcp')!,
                label: words.phoneMcpAddress,
              ),
              CopyLine(
                'Authorization: Bearer ${key.key}',
                label: words.phoneMcpHeader,
                isSecret: true,
              ),
            ],
          ),
        ),
      ] else if (key != null)
        // The port opens a moment after the switch, or not at all.
        reach.problems.any((port) => port.use == GatewayPort.apiServer)
            ? StepItem(
                words.phoneAgentShut,
                const PortProblems(only: GatewayPort.apiServer),
              )
            : StepItem(words.phoneAgentOpening),
    ]);
  }
}
