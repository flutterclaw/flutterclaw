import 'dart:async';

import 'package:fc_client/fc_client.dart' show MachineKind, TroubleKind;
import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/parts/page_head.dart';
import '../../../words/words.dart';
import '../flow/connect_flow.dart';
import 'connect_page.dart';
import 'find_guide.dart';
import 'link_art.dart';
import 'nearby_list.dart';
import 'trouble_help.dart';

/// One field that takes everything that leads to a machine.
class AddressStep extends StatefulWidget {
  const AddressStep({
    required this.flow,
    required this.step,
    required this.barTitle,
    required this.onClose,
    required this.onScan,
    super.key,
  });

  final ConnectFlow flow;
  final AskAddress step;
  final String barTitle;
  final VoidCallback onClose;
  final VoidCallback onScan;

  @override
  State<AddressStep> createState() => _AddressStepState();
}

class _AddressStepState extends State<AddressStep> {
  late final TextEditingController _input = TextEditingController(
    text: widget.step.input,
  )..addListener(_onTyped);

  void _onTyped() => setState(() {});

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  void _look([String? text]) {
    FocusManager.instance.primaryFocus?.unfocus();
    unawaited(widget.flow.look(text ?? _input.text));
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final trouble = widget.step.trouble;
    final moving = widget.flow.moving;
    // The field itself is wrong, and the text next to it says so.
    final isTypo = trouble?.kind == TroubleKind.notAnAddress;
    return ConnectPage(
      flow: widget.flow,
      barTitle: widget.barTitle,
      onClose: widget.onClose,
      stage: LinkStage.apart,
      title: moving == null
          ? words.machinesWhere
          : words.machinesMoveWhere(moving.nameIn(context)),
      text: moving == null ? words.machinesWhereWhy : words.machinesMoveWhy,
      action: FcButton(
        label: words.machinesContinue,
        size: FcButtonSize.large,
        expand: true,
        onPressed: _input.text.trim().isEmpty ? null : _look,
      ),
      children: [
        Inset(
          child: FcTextField(
            controller: _input,
            label: words.machinesAddress,
            hint: words.machinesAddressHint,
            icon: FcIcon.link,
            error: isTypo ? words.trouble(trouble!) : null,
            pasteButton: true,
            autocorrect: false,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.go,
            onSubmitted: _look,
          ),
        ),
        if (trouble != null && !isTypo)
          Inset(
            top: FcSpace.x4,
            child: TroubleHelp(
              trouble,
              // A code that is used up stays used up.
              onRetry:
                  _input.text.trim().isEmpty ||
                      trouble.kind == TroubleKind.codeExpired
                  ? null
                  : _look,
              onUse: _look,
              onFind: () => showFindGuide(context),
              onSignIn: _look,
            ),
          ),
        NearbyList(onUse: _look),
        FcSection(
          children: [
            FcButtonRow(
              icon: FcIcon.scan,
              label: words.machinesScan,
              onPressed: widget.onScan,
            ),
            FcButtonRow(
              icon: FcIcon.question,
              label: words.machinesFind,
              onPressed: () => showFindGuide(
                context,
                kind: trouble?.kind == TroubleKind.codeExpired
                    ? MachineKind.openClaw
                    : null,
              ),
            ),
          ],
        ),
      ],
    );
  }
}
