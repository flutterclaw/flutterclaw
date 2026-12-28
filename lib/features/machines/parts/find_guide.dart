import 'package:fc_client/fc_client.dart' show MachineKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/widgets.dart';

import '../../../app/parts/steps.dart';
import '../../../words/words.dart';

/// Explains where the address of a machine, or a code, comes from. [kind] is
/// the program whose page is shown first.
Future<void> showFindGuide(BuildContext context, {MachineKind? kind}) =>
    showFcSheet(
      context,
      title: context.words.machinesFindTitle,
      initial: 0.75,
      builder: (context) => _FindGuide(first: kind ?? MachineKind.hermes),
    );

class _FindGuide extends StatefulWidget {
  const _FindGuide({required this.first});

  final MachineKind first;

  @override
  State<_FindGuide> createState() => _FindGuideState();
}

class _FindGuideState extends State<_FindGuide> {
  late MachineKind _kind = widget.first;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    return SingleChildScrollView(
      padding: EdgeInsetsDirectional.fromSTEB(
        FcSpace.x5,
        FcSpace.x2,
        FcSpace.x5,
        FcSpace.x8 + MediaQuery.paddingOf(context).bottom,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          FcChoice<MachineKind>(
            label: words.machinesFindWhich,
            options: const {
              MachineKind.hermes: 'Hermes',
              MachineKind.openClaw: 'OpenClaw',
              MachineKind.phone: 'FlutterClaw',
            },
            value: _kind,
            onChanged: (kind) => setState(() => _kind = kind),
          ),
          const SizedBox(height: FcSpace.x6),
          ...switch (_kind) {
            MachineKind.hermes => _hermes(words),
            MachineKind.openClaw => _openClaw(words),
            MachineKind.phone => _phone(words),
          },
        ],
      ),
    );
  }

  List<Widget> _hermes(Words words) => [
    _Heading(words.machinesFindAtHome, words.machinesFindAtHomeWhy),
    Steps([
      StepItem(
        words.machinesFindPasswordSet,
        const CopyLine('hermes webapp password'),
      ),
      StepItem(words.machinesFindHermesRestart, const CopyLine(_restart)),
      StepItem(
        words.machinesFindLanOpen,
        const CopyLine('hermes webapp --host 0.0.0.0 --no-open'),
      ),
    ]),
    const SizedBox(height: FcSpace.x8),
    _Heading(words.machinesFindAnywhere, words.machinesFindAnywhereWhy),
    Steps([
      StepItem(words.machinesFindTailscale),
      StepItem(
        words.machinesFindServe,
        const CopyLine('tailscale serve --bg 9120'),
      ),
      StepItem(
        words.machinesFindAccount,
        const CopyLine('hermes auth add nous'),
      ),
      StepItem(
        words.machinesFindRegister,
        const CopyLine('hermes webapp register --public-url https://…ts.net'),
      ),
      StepItem(
        words.machinesFindHermesOpen,
        const CopyLine('hermes webapp --host 127.0.0.1 --no-open'),
      ),
      StepItem(words.machinesFindHermesRestart, const CopyLine(_restart)),
      StepItem(words.machinesFindEnter),
    ]),
  ];

  static const String _restart = 'hermes gateway restart --detach';

  List<Widget> _openClaw(Words words) => [
    _Heading(words.machinesFindCode, words.machinesFindCodeWhy),
    Steps([
      StepItem(words.machinesFindQr, const CopyLine('openclaw qr')),
      StepItem(words.machinesFindScan),
    ]),
    const SizedBox(height: FcSpace.x8),
    _Heading(words.machinesFindClosed, words.machinesFindClosedWhy),
    Steps([
      StepItem(
        words.machinesFindClosedServe,
        const CopyLine('openclaw config set gateway.tailscale.mode serve'),
      ),
      StepItem(
        words.machinesFindClosedRestart,
        const CopyLine('openclaw gateway restart'),
      ),
    ]),
  ];

  List<Widget> _phone(Words words) => [
    Steps([
      StepItem(words.machinesFindPhoneOpen),
      StepItem(words.machinesFindPhoneReach),
      StepItem(words.machinesFindPhoneScan),
    ]),
  ];
}

class _Heading extends StatelessWidget {
  const _Heading(this.title, this.text);

  final String title;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: FcSpace.x5),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: WholeWords(
            title,
            style: context.type.heading.copyWith(color: context.colors.text),
          ),
        ),
        const SizedBox(height: FcSpace.x1),
        WholeWords(
          text,
          style: context.type.callout.copyWith(
            color: context.colors.textSecondary,
          ),
        ),
      ],
    ),
  );
}
