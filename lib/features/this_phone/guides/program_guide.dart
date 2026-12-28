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
import '../reach.dart';
import 'guide_frame.dart';

/// Any other program: a key with a name, and what may be done with it.
class ProgramGuide extends ConsumerStatefulWidget {
  const ProgramGuide({super.key});

  @override
  ConsumerState<ProgramGuide> createState() => _ProgramGuideState();
}

class _ProgramGuideState extends ConsumerState<ProgramGuide>
    with Acting<ProgramGuide> {
  final TextEditingController _name = TextEditingController();
  bool _canApprove = false;
  bool _canAdminister = false;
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
        canApprove: _canApprove,
        canAdminister: _canAdminister,
      );
      if (mounted) setState(() => _key = key);
    });
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final key = _key;
    if (key == null) {
      return Steps([
        StepItem(
          words.phoneProgramName,
          FcTextField(
            controller: _name,
            label: words.phoneNameLabel,
            hint: words.phoneProgramHint,
            textCapitalization: TextCapitalization.words,
          ),
        ),
        StepItem(
          words.phoneProgramMay,
          Column(
            spacing: FcSpace.x2,
            children: [
              FcSwitchRow(
                title: words.phoneMayApprove,
                subtitle: words.phoneMayApproveWhy,
                value: _canApprove,
                onChanged: (value) => setState(() => _canApprove = value),
              ),
              FcSwitchRow(
                title: words.phoneMayChange,
                subtitle: words.phoneMayChangeWhy,
                value: _canAdminister,
                onChanged: (value) => setState(() => _canAdminister = value),
              ),
            ],
          ),
        ),
        StepItem(
          words.phoneProgramMake,
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FcButton(
              label: words.phoneMakeKey,
              busy: isBusy(),
              onPressed: _name.text.trim().isEmpty ? null : _make,
            ),
          ),
        ),
      ]);
    }
    final reach = Reach(
      ref.watch(thisPhoneProvider).connections.status.watch(context),
    );
    final forAgents = reach.addressFor(GatewayPort.apiServer, path: '/v1');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: FcSpace.x3,
      children: [
        WholeWords(
          words.phoneProgramDone(key.client.label),
          style: context.type.body.copyWith(color: context.colors.text),
        ),
        CopyLine(
          addressIn(context, ref, GatewayPort.hermes),
          label: words.phoneAddressLabel,
        ),
        if (forAgents != null)
          CopyLine(forAgents, label: words.phoneAddressOpenAi),
        FreshKey(key.key, label: words.phoneKeyLabel),
        const SizedBox(height: FcSpace.x2),
        FcButton(
          label: words.appDone,
          size: FcButtonSize.large,
          expand: true,
          onPressed: () => Navigator.pop(context),
        ),
      ],
    );
  }
}
