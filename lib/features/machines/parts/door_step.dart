import 'package:fc_client/fc_client.dart';
import 'package:fc_design/fc_design.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../../../app/look/machines.dart';
import '../../../app/parts/page_head.dart';
import '../../../words/words.dart';
import '../flow/connect_flow.dart';
import '../flow/remedy.dart';
import 'connect_page.dart';
import 'find_guide.dart';
import 'link_art.dart';
import 'trouble_help.dart';

/// The machine is found. What it is, whether the way to it is safe, and the one
/// thing that is missing.
class DoorStep extends StatefulWidget {
  const DoorStep({
    required this.flow,
    required this.step,
    required this.barTitle,
    required this.onClose,
    super.key,
  });

  final ConnectFlow flow;
  final AtTheDoor step;
  final String barTitle;
  final VoidCallback onClose;

  @override
  State<DoorStep> createState() => _DoorStepState();
}

class _DoorStepState extends State<DoorStep> {
  final TextEditingController _key = TextEditingController();

  Door get _door => widget.step.door;
  SignInWay get _way => widget.step.way;
  bool get _needsKey => _way == SignInWay.key && !_door.hasSecretFor(_way);

  /// A key that was part of the input and was refused has to be typed anew.
  bool get _asksForKey =>
      _way == SignInWay.key &&
      (_needsKey || widget.step.trouble?.kind == TroubleKind.rejected);

  @override
  void initState() {
    super.initState();
    _key.addListener(_onTyped);
  }

  @override
  void didUpdateWidget(DoorStep oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.step.way != _way) _key.clear();
  }

  void _onTyped() => setState(() {});

  @override
  void dispose() {
    _key.dispose();
    super.dispose();
  }

  void _go() {
    if (_asksForKey && _key.text.trim().isEmpty) return;
    FocusManager.instance.primaryFocus?.unfocus();
    widget.flow.signIn(key: _asksForKey ? _key.text : null);
  }

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final door = _door;
    final found = door.found;
    final trouble = widget.step.trouble;
    final wasRefused =
        _way == SignInWay.key && trouble?.kind == TroubleKind.rejected;
    final others = [
      for (final way in door.ways)
        if (way != _way) way,
    ];
    return ConnectPage(
      flow: widget.flow,
      barTitle: widget.barTitle,
      onClose: widget.onClose,
      stage: LinkStage.near,
      title: door.name,
      isNews: true,
      text: switch (_way) {
        SignInWay.browser => words.machinesBrowserWhy,
        SignInWay.key when _asksForKey => switch (door.kind) {
          MachineKind.openClaw => words.machinesKeyWhyOpenClaw,
          _ => words.machinesKeyWhyHermes,
        },
        SignInWay.key || SignInWay.setupCode => words.machinesKeyGiven,
        SignInWay.approval => words.machinesApprovalWhy,
        SignInWay.none => words.machinesNothingNeeded,
      },
      action: FcButton(
        label: switch (_way) {
          SignInWay.browser => words.machinesOpenBrowser,
          SignInWay.approval => words.machinesAskForAccess,
          _ => words.machinesConnect,
        },
        size: FcButtonSize.large,
        expand: true,
        onPressed: _asksForKey && _key.text.trim().isEmpty ? null : _go,
      ),
      children: [
        if (widget.flow.moving case final machine? when trouble == null)
          Inset(
            child: FcBanner(
              tone: FcTone.neutral,
              icon: FcIcon.lock,
              text: words.machinesMoveProve(machine.nameIn(context)),
            ),
          ),
        if (widget.flow.moving != null && trouble == null)
          const SizedBox(height: FcSpace.x4),
        if (trouble != null && !wasRefused)
          Inset(
            child: TroubleHelp(
              trouble,
              kind: door.kind,
              // The button below does the same.
              onRetry: remedyFor(trouble, kind: door.kind) is RunThere
                  ? null
                  : _asksForKey
                  ? null
                  : _go,
              onFind: () => showFindGuide(context, kind: door.kind),
            ),
          ),
        if (_asksForKey)
          Inset(
            top: trouble != null && !wasRefused ? FcSpace.x5 : 0,
            child: FcTextField(
              controller: _key,
              label: words.machinesKey,
              secret: true,
              pasteButton: true,
              icon: FcIcon.key,
              error: wasRefused ? words.machinesKeyRefused : null,
              help: words.machinesKeyKept,
              textInputAction: TextInputAction.go,
              onSubmitted: (_) => _go(),
            ),
          ),
        if (found != null) _Facts(found),
        if (others.isNotEmpty)
          FcSection(
            children: [
              for (final way in others)
                FcButtonRow(
                  icon: switch (way) {
                    SignInWay.browser => FcIcon.web,
                    SignInWay.key => FcIcon.key,
                    _ => FcIcon.approval,
                  },
                  label: wayIn(words, way),
                  onPressed: () => widget.flow.choose(way),
                ),
            ],
          ),
      ],
    );
  }
}

/// The program, the address, and who could read along.
class _Facts extends StatelessWidget {
  const _Facts(this.found);

  final FoundMachine found;

  @override
  Widget build(BuildContext context) {
    final words = context.words;
    final program = found.kind.programName ?? '';
    return FcSection(
      children: [
        FcRow(
          icon: FcIcon.computer,
          title: switch (found.version) {
            final version? => words.machinesProgram(program, version),
            null => program,
          },
          subtitle: words.revealed(found.address),
        ),
        found.isEncrypted
            ? FcRow(
                icon: FcIcon.lock,
                title: words.machinesEncrypted,
                subtitle: words.machinesEncryptedWhy,
              )
            : FcRow(
                icon: FcIcon.unlock,
                title: words.machinesNotEncrypted,
                subtitle: words.machinesNotEncryptedWhy,
              ),
      ],
    );
  }
}
